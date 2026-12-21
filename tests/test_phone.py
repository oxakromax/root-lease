"""Run with: python3 -m unittest discover tests   (needs openssl; no root, no phone)."""

import base64
import hashlib
import importlib.machinery
import importlib.util
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
SRC = Path(__file__).resolve().parent.parent / "sbin/root-lease-grant"
loader = importlib.machinery.SourceFileLoader("grant", str(SRC))
spec = importlib.util.spec_from_loader("grant", loader)
grant = importlib.util.module_from_spec(spec)
loader.exec_module(grant)

REASON = "Grant root access (passwordless sudo) for 30m. Requested by: bash ← claude"
COMMAND = [grant.GRANT_BIN, "grant", "30m"]
MAILBOX = "A" * 22


def b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


class Phone:
    """Signs like the phone does, with openssl."""

    def __init__(self, folder: str, name: str) -> None:
        self.key = f"{folder}/{name}.pem"
        subprocess.run(
            ["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", self.key], check=True
        )
        self.spki = subprocess.run(
            ["openssl", "ec", "-in", self.key, "-pubout", "-outform", "DER"], capture_output=True, check=True
        ).stdout

    def sign(self, message: bytes) -> bytes:
        return subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", self.key], input=message, capture_output=True, check=True
        ).stdout


class VerifyProofTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.phone = Phone(cls.tmp.name, "real")
        cls.other = Phone(cls.tmp.name, "otro")

    def setUp(self) -> None:
        self.now = 1_800_000_000
        self.rid = b64(b"0123456789abcdef")

    def proof(self, *, signer=None, alg="ES256", mailbox=MAILBOX, request=None, body=None, raw_request=None) -> dict:
        req = {
            "v": 2, "id": self.rid, "reason": REASON, "command": COMMAND, "inputs": [], "cwd": "/", "host": "pc",
            "requester": "claude", "createdAt": self.now - 5, "expiresAt": self.now + 295, "ephPub": "",
        } | (request or {})
        p = raw_request or json.dumps(req).encode()
        h = hashlib.sha256(grant.lp(b"vistobueno/v1/request", mailbox.encode(), self.rid.encode(), p)).digest()
        b = json.dumps({
            "v": 2, "id": self.rid, "requestHash": b64(h), "decision": "approve", "ephPub": "", "nonce": "", "ct": "",
            "decidedAt": self.now, "remember": 0, "autoKey": "",
        } | (body or {})).encode()
        sig = (signer or self.phone).sign(
            grant.lp(b"vistobueno/v1/response", mailbox.encode(), self.rid.encode(), h, b)
        )
        return {"request": b64(p), "response": {"body": b64(b), "alg": alg, "sig": b64(sig)}}

    def verify(self, proof, *, not_before=None, last_id="", reason=REASON, command=COMMAND):
        raw = proof if isinstance(proof, bytes) else json.dumps(proof).encode()
        return grant.verify_phone_proof(
            raw, {"mailbox": MAILBOX, "spki": self.phone.spki}, reason, command,
            self.now - 10 if not_before is None else not_before, self.now, last_id, Path(self.tmp.name),
        )

    def assertRejected(self, *args, **kwargs) -> None:
        with self.assertRaises((ValueError, KeyError, TypeError)):
            self.verify(*args, **kwargs)

    def test_accepts_the_exact_request(self) -> None:
        self.assertEqual(self.verify(self.proof()), self.rid)

    def test_rejects_other_keys_and_altered_data(self) -> None:
        self.assertRejected(self.proof(signer=self.other))
        self.assertRejected(self.proof(mailbox="B" * 22))
        altered = self.proof()
        req = json.loads(grant.unb64(altered["request"]))
        altered["request"] = b64(json.dumps(req | {"cwd": "/x"}).encode())
        self.assertRejected(altered)
        no_sig = self.proof()
        no_sig["response"]["sig"] = ""
        self.assertRejected(no_sig)

    def test_rejects_algorithms_without_fingerprint(self) -> None:
        for alg in ("ES256A", "HS256", "none", ""):
            self.assertRejected(self.proof(alg=alg))

    def test_rejects_an_approval_for_something_else(self) -> None:
        # All correctly signed by the real phone, but for another request.
        self.assertRejected(self.proof(request={"reason": "Publish to npm"}))
        self.assertRejected(self.proof(request={"command": ["/usr/bin/npm", "publish"]}))
        self.assertRejected(self.proof(), reason=REASON.replace("30m", "8h"))
        self.assertRejected(self.proof(), command=[grant.GRANT_BIN, "grant", "8h"])
        self.assertRejected(self.proof(request={"inputs": [{"name": "X"}]}))

    def test_rejects_old_future_or_repeated_approvals(self) -> None:
        self.assertRejected(self.proof(), not_before=self.now - 4)
        self.assertRejected(self.proof(request={"expiresAt": self.now}))
        self.assertRejected(self.proof(request={"createdAt": self.now + 1}))
        self.assertRejected(self.proof(request={"expiresAt": self.now + 5000}))
        self.assertRejected(self.proof(request={"createdAt": True}))
        self.assertRejected(self.proof(), last_id=self.rid)

    def test_rejects_wrong_bodies(self) -> None:
        for body in ({"decision": "deny"}, {"id": b64(b"x" * 16)}, {"requestHash": b64(b"x" * 32)}, {"v": 1}):
            self.assertRejected(self.proof(body=body))

    def test_rejects_duplicate_keys_and_garbage(self) -> None:
        p = json.loads(grant.unb64(self.proof()["request"]))
        dup = json.dumps(p).replace("{", '{"reason": "Turn on the light", ', 1).encode()
        self.assertRejected(self.proof(raw_request=dup))
        for raw in (b"", b"null", b"[]", b"{}", b"\xff", b'{"request":1,"response":{"alg":"ES256"}}'):
            self.assertRejected(raw)


class FlowTest(unittest.TestCase):
    """PIN dialog and phone at the same time, with a fake csign and a fake dialog."""

    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.granted: list[str] = []
        self.cfg = {"user": "x", "uid": None, "gid": None, "home": tmp.name, "lang": "C.UTF-8", "timeout": 60}
        real_popen = subprocess.Popen

        def popen(*args, **kwargs):  # cannot change user without root
            for k in ("user", "group", "extra_groups"):
                kwargs.pop(k, None)
            return real_popen(*args, **kwargs)

        for target, value in (
            ("PROMPT_BIN", str(self.dir / "prompt")),
            ("PHONE_LAST_FILE", self.dir / "last"),
            ("FAIL_DELAY_SECONDS", 0),
            ("LANG_CODE", "en"),
            ("save_faillock", lambda *a: None),
            ("notify_user", lambda *a: None),
            ("user_gui_env", lambda cfg: {"PATH": "/usr/bin:/bin"}),
            ("verify_pin", lambda pin: pin == "1234"),
            ("activate_lease", lambda cfg, duration: self.granted.append(duration)),
        ):
            p = mock.patch.object(grant, target, value)
            p.start()
            self.addCleanup(p.stop)
        p = mock.patch.object(grant.subprocess, "Popen", popen)
        p.start()
        self.addCleanup(p.stop)

    def script(self, name: str, body: str) -> str:
        path = self.dir / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)
        return str(path)

    def run_flow(self, csign: str | None, prompt: str, *, gui=True, verified=True) -> tuple[str, float]:
        self.script("prompt", prompt)
        verifier = mock.Mock(return_value="id") if verified else mock.Mock(side_effect=ValueError)
        start = time.monotonic()
        message = ""
        with mock.patch.object(grant, "verify_phone_proof", verifier):
            phone = None
            if csign is not None:
                linked = {"csign": self.script("csign", csign), "mailbox": MAILBOX, "spki": b""}
                phone = grant.PhoneApproval(self.cfg, linked, "30m", "bash")
            try:
                grant.approve_and_activate(
                    self.cfg, "30m", "bash", {"fails": 0, "locked_until": 0.0}, gui, phone
                )
            except SystemExit as e:
                message = str(e.code)
            finally:
                if phone:
                    phone.cancel()
        return message, time.monotonic() - start

    def test_phone_approval_closes_the_dialog(self) -> None:
        _, took = self.run_flow("sleep 0.3; echo '{}'", "exec sleep 30")
        self.assertEqual(self.granted, ["30m"])
        self.assertLess(took, 5)

    def test_phone_denial_closes_the_dialog(self) -> None:
        msg, took = self.run_flow("exit 120", "exec sleep 30")
        self.assertEqual(self.granted, [])
        self.assertIn("rejected", msg)
        self.assertLess(took, 5)

    def test_pin_wins_and_withdraws_the_phone_request(self) -> None:
        mark = self.dir / "withdrawn"
        csign = f"trap 'touch {mark}; exit 143' TERM; while :; do sleep 0.05; done"
        self.run_flow(csign, "sleep 0.3; echo 1234")
        self.assertEqual(self.granted, ["30m"])
        self.assertTrue(mark.exists())

    def test_cancelled_dialog_withdraws_the_phone_request(self) -> None:
        mark = self.dir / "withdrawn"
        csign = f"trap 'touch {mark}; exit 143' TERM; while :; do sleep 0.05; done"
        msg, _ = self.run_flow(csign, "sleep 0.3; exit 1")
        self.assertEqual(self.granted, [])
        self.assertIn("cancelled", msg)
        self.assertTrue(mark.exists())

    def test_csign_exit_zero_is_not_an_approval(self) -> None:
        # The fake approval must neither grant root nor close the dialog.
        msg, _ = self.run_flow("echo '{}'", "sleep 0.5; exit 1", verified=False)
        self.assertEqual(self.granted, [])
        self.assertIn("cancelled", msg)

    def test_pin_still_works_when_the_phone_fails(self) -> None:
        self.run_flow("exit 124", "sleep 0.3; echo 1234")
        self.assertEqual(self.granted, ["30m"])

    def test_wrong_pin_never_grants(self) -> None:
        msg, _ = self.run_flow(None, "echo 0000")
        self.assertEqual(self.granted, [])
        self.assertIn("Locked", msg)

    def test_without_screen_only_the_phone_decides(self) -> None:
        self.run_flow("echo '{}'", "echo 1234", gui=False)
        self.assertEqual(self.granted, ["30m"])
        self.granted.clear()
        self.run_flow("exit 124", "echo 1234", gui=False)
        self.assertEqual(self.granted, [])


class LoadPhoneTest(unittest.TestCase):
    def load(self, data: dict) -> dict | None:
        fake = mock.MagicMock()
        fake.exists.return_value = True
        fake.lstat.return_value = mock.Mock(st_mode=0o100600, st_uid=0)
        fake.read_text.return_value = json.dumps(data)
        with mock.patch.object(grant, "PHONE_PATH", fake):
            return grant.load_phone()

    def test_reads_csign_and_the_key_written_before_the_rename(self) -> None:
        spki = b64(b"k" * 91)
        for key in ("csign", "vb"):  # "vb": phone.json written by older versions
            phone = self.load({key: "/bin/sh", "mailbox": MAILBOX, "spki": spki})
            self.assertEqual(phone["csign"], "/bin/sh")

    def test_missing_binary_falls_back_to_the_pin(self) -> None:
        with mock.patch("sys.stderr"):
            self.assertIsNone(self.load({"csign": "/nonexistent/csign", "mailbox": MAILBOX, "spki": ""}))


class LanguageTest(unittest.TestCase):
    def pick(self, configured="", saved="", **env) -> str:
        return grant.pick_language(configured, env, saved)

    def test_follows_the_locale_like_gettext(self) -> None:
        self.assertEqual(self.pick(LANG="es_CL.UTF-8"), "es")
        self.assertEqual(self.pick(LANG="pt_BR.UTF-8"), "pt")
        self.assertEqual(self.pick(LANG="ES_ES.UTF-8"), "es")
        self.assertEqual(self.pick(LANG="de_DE.UTF-8"), "en")
        self.assertEqual(self.pick(LC_ALL="C", LANG="es_CL.UTF-8"), "en")  # LC_ALL wins
        self.assertEqual(self.pick(LC_MESSAGES="pt_BR.UTF-8", LANG="es_CL.UTF-8"), "pt")
        self.assertEqual(self.pick(LANG="en_US.UTF-8", LANGUAGE="de:pt_BR:es"), "pt")
        self.assertEqual(self.pick(LANG="C", LANGUAGE="es"), "en")  # gettext ignores LANGUAGE under C
        self.assertEqual(self.pick(), "en")

    def test_install_choice_beats_the_locale(self) -> None:
        self.assertEqual(self.pick("pt", LANG="es_CL.UTF-8"), "pt")
        self.assertEqual(self.pick("", LANG="es_CL.UTF-8", saved="en_US.UTF-8"), "es")

    def test_saved_locale_covers_runs_without_one(self) -> None:  # the expiry timer
        with mock.patch.dict(grant.os.environ, {}, clear=True):
            self.assertEqual(grant.language_from({"lang": "pt_BR.UTF-8"}), "pt")
            self.assertEqual(grant.language_from({"language": "es", "lang": "pt_BR.UTF-8"}), "es")

    def test_messages_follow_the_language(self) -> None:
        for code, word in (("en", "rejected"), ("es", "rechazada"), ("pt", "recusado")):
            with mock.patch.object(grant, "LANG_CODE", code):
                self.assertIn(word, grant.t(
                    "root-lease request rejected from the phone.",
                    "Solicitud de root-lease rechazada desde el celular.",
                    "Pedido de root-lease recusado pelo celular.",
                ))

if __name__ == "__main__":
    unittest.main()
