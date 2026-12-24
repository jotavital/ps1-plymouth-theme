[English](README.md) · **Português (BR)**

# PS1 Plymouth Theme

Um tema leve e em alta nitidez da intro clássica do **PlayStation 1 (PSX)** para **Plymouth**, construído com uma arquitetura híbrida que combina **transições nativas a 50 FPS** com **sprites PNG recortados em resolução 1080p nativa**.

![preview do ps1-plymouth-theme](assets/preview.gif)

## Por que híbrido em vez de frames de vídeo brutos?

Converter 15 segundos de vídeo Full HD diretamente em imagens gera mais de 300 PNGs pesados (~30–80 MB no `initramfs` e ~2,4 GB de RAM descomprimida durante o boot).

Como a maior parte da intro do PS1 é composta de fundos sólidos (preto/branco) e fades suaves de opacidade, o `ps1-plymouth-theme` extrai apenas o **morph real do losango SCE** (18 sprites recortados) junto com os logos e textos estáticos:

- **Tamanho total do tema:** ~1,1 MB (impacto mínimo no `initramfs`)
- **Consumo estimado de RAM:** ~20–25 MB (vs. ~2,4 GB na abordagem bruta)
- **Nítido em qualquer monitor:** sprites 1080p nativos com escala proporcional para `720p`, `1080p`, `1440p`, `4K`, `21:9` ultrawide e `4:3`, sem faixas laterais
- **Zero dependências para instalar:** os PNGs já vêm prontos em `theme/ps1/` (não precisa de `ffmpeg` nem `python3`)

## Recursos

- **Sequência clássica do PS1:** fade preto → branco, morph do losango Sony Computer Entertainment, `SONY` / `COMPUTER ENTERTAINMENT™`, transição para preto puro, logo 3D do PlayStation, `PlayStation™` e licença SCEA opcional — segurando no frame final (sem loop).
- **Shutdown e reboot otimizados:** pula a tela branca e exibe diretamente o logo 3D do PlayStation no fundo preto com fade suave.
- **Compatível com criptografia de disco (LUKS):** se o prompt de senha aparecer (mesmo durante a tela branca da Sony), o tema muda para fundo preto, exibe o logo PlayStation acima do centro e desenha texto branco e bolinhas (`bullet.png`) com alto contraste.
- **Modo de atualização:** mantém o logo do PlayStation sobre fundo preto com indicador de progresso.
- **Instalador multi-distro à prova de bugs:** detecta a distro, verifica o plugin `script.so`, o espaço livre em `/boot` e o gerador de `initramfs`, faz backup do tema anterior e suporta `--dry-run` e `--uninstall`.

## Instalação Rápida

```bash
git clone https://github.com/jotavital/ps1-plymouth-theme.git
cd ps1-plymouth-theme
sudo ./install.sh
```

Para simular todas as verificações sem alterar o sistema:

```bash
./install.sh --dry-run
```

## Opções de Personalização

| Flag | Padrão | Descrição |
| --- | --- | --- |
| `--speed classic\|fast` | `classic` | `classic` (~9,5s, ritmo fiel ao console) ou `fast` (~5,5s, ideal para SSD/NVMe) |
| `--variant classic\|clean` | `classic` | `classic` exibe `PlayStation™` + licença SCEA; `clean` exibe apenas logo + `PlayStation™` |
| `--dry-run` | — | Simula as verificações e exibe as ações planejadas sem usar `sudo` |
| `--preview [SEG]` | `10` | Somente prévia em janela via `plymouth-x11` (não instala nem reconstrói `initramfs`; pode ser combinado com `--speed` e `--variant` temporariamente) |
| `--preview-mode boot\|shutdown` | `boot` | Escolhe se `--preview` mostra a sequência de `boot` ou a tela de `shutdown` |
| `--uninstall` | — | Remove o tema `ps1` e restaura o tema Plymouth anterior |
| `-h, --help` | — | Exibe a ajuda |

Exemplos:

```bash
# Ritmo mais rápido para NVMe + tela preta minimalista
sudo ./install.sh --speed fast --variant clean

# Prévia do tema instalado por 12 segundos (não reinstala)
sudo ./install.sh --preview 12

# Testar temporariamente outra combinação sem alterar a instalação atual
sudo ./install.sh --speed fast --variant clean --preview 8

# Prévia da tela de desligamento
sudo ./install.sh --preview 5 --preview-mode shutdown

# Voltar ao tema Plymouth anterior
sudo ./install.sh --uninstall
```

## Distribuições Suportadas

| Família | Ativação e Initramfs |
| --- | --- |
| Debian / Ubuntu / Zorin OS / Linux Mint / Pop!_OS | `update-alternatives` + `update-initramfs -u` |
| Fedora / RHEL / Nobara / AlmaLinux / Rocky / openSUSE | `plymouth-set-default-theme -R ps1` (fallback: `dracut`) |
| Arch Linux / Manjaro / EndeavourOS / CachyOS / Garuda | `plymouth-set-default-theme ps1` + `mkinitcpio -P` / `dracut` / `booster` |
| Outras distros (Void, Solus, genéricas) | `/etc/plymouth/plymouthd.conf` (com backup) + ferramenta detectada |

> **Nota para Arch Linux:** verifique se o hook `plymouth` está presente em `HOOKS=` no `/etc/mkinitcpio.conf`. O `install.sh` checa isso automaticamente e avisa se estiver faltando.

## Reconstruir Assets do Vídeo

O repositório inclui o vídeo de referência em `src/ps1-intro.mp4` e o script reprodutível em `scripts/extract-assets.py` (usa `gst-launch-1.0` ou `ffmpeg` + `Pillow`):

```bash
python3 scripts/extract-assets.py
./scripts/package-release.sh v1.0.0
```

## Instalação via Agente CLI (Claude Code, Antigravity/AGY, Codex)

Consulte [AGENT_INSTALL.md](AGENT_INSTALL.md) para um guia seguro de inspeção e instalação assistida.

## Notas e Limitações

- **Sem áudio no boot:** o Plymouth roda antes do PipeWire/PulseAudio subir, então o som clássico do PS1 não pode tocar durante a inicialização.
- **Boots muito rápidos (SSD/NVMe):** se o PC chegar no login em 5–7s, use `--speed fast` para ver as duas telas completas.

## Licença

[MIT](LICENSE)
