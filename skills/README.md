# skills

Personal agent skills. Source of truth lives here; `~/.agents/skills/<name>` is a symlink.

## Install one skill

```bash
cd ~/dotfiles/skills
make list
make link-pinecil-firmware
make unlink-pinecil-firmware
make link-es15-firmware
make unlink-es15-firmware
```

Same actions with a variable:

```bash
make link SKILL=pinecil-firmware
make unlink SKILL=pinecil-firmware
make link SKILL=es15-firmware
make unlink SKILL=es15-firmware
```

`link` refuses to replace an existing path. `unlink` removes only a symlink that points back at this folder.
