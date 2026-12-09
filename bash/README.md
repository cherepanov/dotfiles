# bash

Personal interactive shell config. Not installed automatically — review, then symlink:

```bash
cp -a ~/.bashrc ~/.bashrc.bak.$(date +%Y%m%d)
ln -sf ~/dotfiles/bash/bashrc ~/.bashrc
```

**Requires** `bash/bashrc` and `bash/npm-completion.bash` to live together (completion snippet is sourced via `BASH_SOURCE`).

## Caveats

1. **`alias cat=bat_alias_wrapper`** — fine interactively; can break scripts that expect binary-safe `cat`.
2. **`gsettings … color-scheme`** — GNOME schema; on Pop COSMIC it usually tracks the theme. If not, bat stays on one branch.
3. **`_nr_complete`** needs **`jq`** on `PATH`.
4. Regenerate npm completion with `npm completion` if npm changes the snippet.

## Layout

| File | Purpose |
|------|---------|
| `bashrc` | Main config |
| `npm-completion.bash` | `npm` tab completion |
