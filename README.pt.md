# root-lease

[English](README.md) · [Español](README.es.md) · **Português**

Acesso `sudo` temporário, **100% na RAM (`tmpfs`)**, **aprovado com um PIN ou pelo celular** e com expiração automática via `systemd`.

Feito para dar a agentes de IA (Claude Code, Antigravity, Codex etc.) ou scripts sem TTY acesso `root` durante uma janela controlada (`15m`, `30m`, `1h`, no máximo `8h`), sem digitar sua senha a cada comando nem deixar regras `NOPASSWD` permanentes no disco.

O root-lease fala inglês, espanhol e português. Veja [Idioma](#idioma).

## Como funciona

- Quando `root-lease 30m` é executado (no seu terminal ou por um agente), abre uma **janela gráfica** (GTK4 + Libadwaita por padrão, ou PyQt6 / `pinentry` como alternativas) que mostra:
  - A **duração pedida**
  - **Qual processo** fez o pedido
  - Um campo para o seu **PIN de aprovação** (e uma contagem regressiva de 5 min até fechar sozinha)
- Se você tem o [Countersign](https://countersign.slimes.dev) (`csign`) pareado, o mesmo pedido **também chega ao seu celular** e você pode aprovar com a digital. Vale a primeira resposta; a outra é retirada. Sem sessão gráfica (por SSH, por exemplo), o celular basta.
- Ao aprovar:
  - Cria `/run/root-lease/lease` na **RAM (`tmpfs`)**, validado com `visudo -cf` e carregado via `@includedir /run/root-lease`.
  - Agenda um timer transitório do `systemd` (`root-lease-expire.timer`) que **apaga o arquivo automaticamente ao vencer** e mostra uma notificação na área de trabalho.
- **Nada sobrevive a um desligamento ou reinício:** `/run` fica em `tmpfs`, então se você desligar o PC ou faltar luz, a permissão some fisicamente da RAM. Também não fica nenhum daemon ou processo residente rodando em segundo plano.

## Segurança

- **Hash `scrypt` legível só pelo `root`:** `/etc/root-lease/pin.hash` (`0600 root:root`).
- **Proteção contra força bruta:** atraso de 2 s por falha e **bloqueio de 15 minutos após 3 tentativas erradas** (fechar a janela não conta como falha).
- **Trocar o PIN ou desbloquear (`set-pin` / `unlock`)** sempre pede a sua senha real do Linux (`sudo -k`).
- **Duração limitada:** entre `10s` e `8h` (o máximo é fixo no helper).
- **Regra mínima no `sudoers`:** só permite `NOPASSWD` para `/usr/local/sbin/root-lease-grant`, que exige o PIN antes de conceder qualquer lease.

### Aprovação pelo celular

- O `install.sh` ativa sozinho se encontrar o `csign` pareado. Se você instalar o Countersign depois, ou parear outro celular, execute `root-lease link-phone`. `root-lease unlink-phone` desativa. Os dois pedem a sua senha real do Linux.
- **O `root` não confia no `csign`.** O `csign` roda com o seu usuário e só transporta as mensagens. O helper guarda uma cópia própria da chave pública do celular (`/etc/root-lease/phone.json`) e verifica se a assinatura corresponde exatamente à duração, ao solicitante e ao momento deste pedido. Substituir o `csign` ou reaproveitar uma aprovação antiga não dá acesso.
- Só vale a assinatura que exige a digital. As respostas automáticas do celular e o app de desktop do Countersign não servem.
- Recusar no celular fecha o diálogo, e cancelar o diálogo retira o pedido do celular. Se o celular ou a rede falharem, o PIN continua funcionando. Com o PIN bloqueado por tentativas erradas, o celular também não pode ser usado.
- Precisa do `openssl` e de uma versão do `csign` com `aprobar --comprobante`.
- Vindo do vistobueno (`vb`, o nome anterior do Countersign): um `phone.json` escrito por versões anteriores continua valendo se o caminho apontar para um binário que existe. Se não, execute `root-lease link-phone` de novo.

## Requisitos e dependências

- Linux com `systemd`, `sudo` e `/run` montado como `tmpfs`.
- **O `./install.sh` instala as dependências que faltarem** (Python 3, `notify-send` e **GTK4 + Libadwaita**, ou **PyQt6** com `--ui qt`) usando o gerenciador de pacotes da sua distro:
  - **Arch / EndeavourOS / Manjaro** (`pacman`)
  - **Ubuntu / Debian / Mint / Pop!_OS** (`apt`)
  - **Fedora / RHEL** (`dnf`)
  - **openSUSE** (`zypper`)
- Se preferir instalar as dependências por conta própria, passe `--no-deps`. Sem GTK4 nem PyQt6, ele usa o `pinentry` como alternativa.

## Instalação

```bash
git clone https://github.com/oxakromax/root-lease.git
cd root-lease
./install.sh
```

Opções úteis do instalador:

```bash
./install.sh --ui gtk          # força GTK4 + Libadwaita (instala se faltar)
./install.sh --ui qt           # usa o diálogo em PyQt6 (instala se faltar)
./install.sh --timeout 180     # muda o tempo limite do diálogo (padrão: 300s)
./install.sh --lang pt         # fixa o idioma: en, es ou pt (padrão: o do seu locale)
./install.sh --no-deps         # pula a instalação automática de pacotes
```

## Uso

```bash
root-lease 30m           # abre o diálogo do PIN e libera o sudo por 30 min (padrão: 30m)
root-lease 1h            # libera por 1 hora (formatos: 15m, 30m, 1h, 1h30m, até 8h)
root-lease status        # mostra se há um lease ativo e quanto tempo falta
root-lease off           # revoga o acesso na hora
root-lease set-pin       # troca o PIN (pede a sua senha real do sudo)
root-lease unlock        # remove o bloqueio após 3 PINs errados (pede sudo real)
root-lease link-phone    # permite aprovar também pelo celular (pede sudo real)
root-lease unlink-phone  # volta a aceitar só o PIN (pede sudo real)
```

## Idioma

As mensagens, o diálogo do PIN, as notificações e o texto que aparece no celular saem em inglês, espanhol ou português:

- `./install.sh --lang en|es|pt` fixa o idioma de tudo.
- Sem `--lang`, o root-lease segue o seu locale (`LC_ALL`, `LC_MESSAGES`, `LANG`, `LANGUAGE`): `es_*` dá espanhol, `pt_*` português e qualquer outro, inglês.

## Integração com agentes de IA (`CLAUDE.md` / `GEMINI.md` / `AGENTS.md`)

Você pode adicionar este bloco às suas instruções globais (por exemplo `~/.claude/CLAUDE.md` ou `~/.gemini/GEMINI.md`):

```markdown
## Acesso root temporário (`root-lease`)
Para tarefas locais que precisam de `sudo` sem TTY, existe o `root-lease`, que libera `sudo` sem senha só na RAM (`/run/root-lease` em `tmpfs`; é apagado quando o timer vence ou quando o PC é desligado ou reiniciado).
- Antes de pedir root, verifique com `sudo -n true` (ou `root-lease status`) se já há um lease ativo.
- Se `sudo -n true` falhar e você precisar rodar comandos como root, explique rapidamente por que precisa de root e execute `root-lease 30m` (ou a duração adequada, no máximo `8h`). Isso abre um diálogo gráfico com a duração e o processo solicitante, para aprovar com o PIN ou cancelar; se houver um celular vinculado, o pedido também chega a ele para aprovar com a digital. Ele espera até 5 minutos: dê esse tempo ao comando. Depois use o `sudo` normalmente.
- Se o usuário cancelar o diálogo, recusar no celular ou o PIN estiver bloqueado, não tente de novo em loop: avise e espere.
- Ao terminar as tarefas como root, lembre (ou ofereça executar) `root-lease off` para revogar antes da hora.
```

## Desinstalação

```bash
./uninstall.sh
```
