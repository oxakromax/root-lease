# root-lease

Acceso `sudo` temporal, **100 % en RAM (`tmpfs`)**, con **aprobación gráfica mediante PIN** y expiración automática vía `systemd`.

Pensado para darle a agentes de IA (Claude Code, Antigravity, Codex, etc.) o scripts sin TTY acceso `root` durante una ventana controlada (`15m`, `30m`, `1h`, máx. `8h`) sin escribir tu contraseña en cada comando ni dejar reglas `NOPASSWD` permanentes en el disco.

## Cómo funciona

- Cuando se ejecuta `root-lease 30m` (desde tu terminal o desde un agente), se levanta una **ventana gráfica** (GTK4 + Libadwaita por defecto, o PyQt6 / `pinentry` como alternativas) mostrando:
  - La **duración solicitada**
  - **Qué proceso** la pidió
  - Un campo para tu **PIN de aprobación** (y cuenta regresiva de cierre automático de 5 min)
- Al aprobar:
  - Crea `/run/root-lease/lease` en **RAM (`tmpfs`)**, validado con `visudo -cf` y cargado mediante `@includedir /run/root-lease`.
  - Programa un timer transitorio de `systemd` (`root-lease-expire.timer`) que **borra el archivo automáticamente al expirar** y muestra una notificación de escritorio.
- **Cero persistencia al apagar o reiniciar:** como `/run` vive en `tmpfs`, si apagas el PC o se corta la luz el permiso desaparece físicamente de la RAM. Tampoco quedan demonios ni procesos residentes corriendo en segundo plano.

## Seguridad

- **Hash `scrypt` solo legible por `root`:** `/etc/root-lease/pin.hash` (`0600 root:root`).
- **Protección contra fuerza bruta:** retardo de 2 s por fallo y **bloqueo de 15 minutos tras 3 intentos fallidos** (cancelar la ventana no cuenta como fallo).
- **Cambiar el PIN o desbloquear (`set-pin` / `unlock`)** siempre exige tu contraseña real de Linux (`sudo -k`).
- **Duración acotada:** entre `10s` y `8h` (máximo fijo en el helper).
- **Regla `sudoers` mínima:** solo permite `NOPASSWD` sobre `/usr/local/sbin/root-lease-grant`, que exige el PIN antes de otorgar cualquier lease.

## Requisitos y dependencias

- Linux con `systemd`, `sudo` y `/run` montado en `tmpfs`.
- **`./install.sh` instala automáticamente las dependencias que falten** (Python 3, `notify-send` y **GTK4 + Libadwaita** —o **PyQt6** si usas `--ui qt`—) detectando el gestor de paquetes de tu distro:
  - **Arch / EndeavourOS / Manjaro** (`pacman`)
  - **Ubuntu / Debian / Mint / Pop!_OS** (`apt`)
  - **Fedora / RHEL** (`dnf`)
  - **openSUSE** (`zypper`)
- Si prefieres instalar las dependencias por tu cuenta, pasa `--no-deps`. Sin GTK4 ni PyQt6, usa automáticamente `pinentry` como respaldo.

## Instalación

```bash
git clone https://github.com/oxakromax/root-lease.git
cd root-lease
./install.sh
```

Opciones útiles del instalador:

```bash
./install.sh --ui gtk          # fuerza GTK4 + Libadwaita (instala si falta)
./install.sh --ui qt           # usa el diálogo en PyQt6 (instala si falta)
./install.sh --timeout 180     # cambia el timeout del diálogo (default: 300s)
./install.sh --no-deps         # omite la instalación automática de paquetes
```

## Uso

```bash
root-lease 30m      # abre el diálogo gráfico de PIN y habilita sudo por 30 min (default: 30m)
root-lease 1h       # habilita por 1 hora (formatos: 15m, 30m, 1h, 1h30m, hasta 8h)
root-lease status   # muestra si hay un lease activo y cuánto tiempo queda
root-lease off      # revoca el acceso inmediatamente
root-lease set-pin  # cambia el PIN (pide tu contraseña real de sudo)
root-lease unlock   # quita el bloqueo tras 3 PINs fallidos (pide sudo real)
```

## Integración con agentes de IA (`CLAUDE.md` / `GEMINI.md` / `AGENTS.md`)

Puedes agregar este bloque a tus instrucciones globales (por ejemplo `~/.claude/CLAUDE.md` o `~/.gemini/GEMINI.md`):

```markdown
## Acceso root temporal (`root-lease`)
Para tareas locales que requieran `sudo` sin TTY, existe `root-lease`, que habilita `sudo` sin contraseña solo en RAM (`/run/root-lease` en `tmpfs`, se borra automáticamente al vencer el timer o al apagar/reiniciar el PC).
- Antes de pedir acceso root, comprueba con `sudo -n true` (o `root-lease status`) si ya hay un lease activo.
- Si `sudo -n true` falla y necesitas correr comandos con root, explica brevemente para qué necesitas root y ejecuta `root-lease 30m` (o la duración adecuada, máx. `8h`): esto levanta un diálogo gráfico mostrando la duración y el proceso solicitante para aprobar con PIN o cancelar. Luego usa `sudo` normal.
- Si el usuario cancela el diálogo o el PIN está bloqueado, no reintentes en bucle: informa y espera.
- Al terminar las tareas con root, recuerda (u ofrece ejecutar) `root-lease off` para revocar antes de tiempo.
```

## Desinstalación

```bash
./uninstall.sh
```
