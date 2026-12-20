# cold

**Move finished folders off your SSD to cheap storage, verified file by file, and get them back with one command.**

```sh
cold push ~/projects/old-client-site
# copies it to your storage, checks every file by checksum, then frees the space
# and leaves old-client-site.cold.txt behind saying where it went

cold fetch old-client-site
# puts it back exactly where it was
```

Your SSD holds what you're working on now. Everything else (finished projects, old renders, last year's footage,
drafts) goes to a big cheap disk: a storage box, a NAS, any server you can SSH into, or a USB drive.

## Why cold

- **Nothing is deleted until the copy is proven.** Every file is compared by checksum before the local copy is
  removed. If anything differs, or the check itself cannot run (a dropped connection), the local copy stays and
  the push stops.
- **You always know where things went.** A small `<name>.cold.txt` note stays in place, and every move is logged
  in a manifest (a copy of it lives in the store too).
- **Getting things back is one command**, by path or by any word in the name. It never overwrites, and the cold
  copy is kept.
- **It refuses the dangerous cases:** git repos with tracked files, folders a running program of yours is
  working in, open files (when `lsof` is installed), symlinks, system folders, top-level folders, `~/.ssh`,
  `~/.gnupg`, your home folder itself, cold's own config and store, and anything you list in `COLD_PROTECT`.
  The checks run again right before the local copy is removed.
- **Automatic, but careful.** Rules like "projects untouched for 14 days" run from cron. `cold auto` only lists
  what would move; `cold auto --apply` moves it, with a size cap per run.
- **Draft folders tidy themselves.** In every `drafts/` folder under the folders you name, keep the newest 3
  versions on the SSD and move the rest to the store (nightly from cron, see below).

## Install

Linux, with `bash`, `rsync` 3.x, `git` and GNU coreutils (standard on Ubuntu, Debian, Fedora and Arch). `git` is
what lets cold recognise and refuse repositories. `lsof` is optional and adds the open-files check. The store
needs `rsync` too (storage boxes and most NAS units with SSH have it).

```sh
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/harsh2399123/cold/main/cold -o ~/.local/bin/cold
chmod +x ~/.local/bin/cold
cold init        # writes ~/.config/cold/config and ~/.config/cold/rules
```

Then open `~/.config/cold/config` and choose a store:

```sh
# A) a server you can ssh into with a key (storage boxes, NAS units with SSH, any VPS)
COLD_REMOTE=user@backup-host     # or an alias from ~/.ssh/config (for a custom port or key)
COLD_DIR=cold                    # folder on that server

# B) a folder on this machine (a mounted NAS share, a USB disk, a second drive)
COLD_REMOTE=
COLD_DIR=/mnt/archive/cold
```

Check it with `cold status`.

## Commands

| Command | What it does |
|---|---|
| `cold push <path>...` | Copy to the store, verify, ask, then remove the local copy and leave a `.cold.txt` note. `--yes` skips the question. |
| `cold fetch <path-or-word>` | Bring it back to where it was. `--to <dir>` restores somewhere else. |
| `cold ls [word]` | What is in cold storage (date, size, original path). |
| `cold verify [word]` | Check every cold copy is still in the store. |
| `cold auto [--apply]` | Apply your rules. Without `--apply` it only lists. |
| `cold drafts [--apply] [--keep N] <dir>...` | In every `drafts/` folder under those dirs, keep the newest N (default 3) and move the rest. |
| `cold status` | Store, free space, manifest, rules. |
| `cold init` | Write the starter config and rules. |

## Rules for `cold auto`

`~/.config/cold/rules`, one rule per line: how long untouched, then a path pattern.

```text
14d ~/projects/*
48h ~/Videos/renders/*
30d ~/Downloads/*.iso
```

The rest of the line after the age is one path pattern, so spaces in folder names are fine. It must start with
`/` or `~`. A folder counts as untouched when nothing inside it changed for that long (`.git`, `node_modules`,
`dist` and `.cache` are ignored). Ages: `30m`, `48h`, `14d`, `2w`. A rule cold cannot read makes `cold auto` fail,
so a cron job notices. Run both jobs nightly:

```cron
0 3 * * * $HOME/.local/bin/cold auto --apply >> $HOME/.local/share/cold/auto.log 2>&1
20 3 * * * $HOME/.local/bin/cold drafts --apply $HOME/projects >> $HOME/.local/share/cold/auto.log 2>&1
```

`cold drafts` looks at every folder named `drafts` (or `COLD_DRAFTS_NAME`) under the folders you give it. Each
file or folder directly inside counts as one version; hidden files and symlinks are skipped, and nothing touched
in the last hour moves. Drafts go to `COLD_DRAFTS_DIR` without a pointer file.

## Settings

All optional, in `~/.config/cold/config` or the environment (the environment wins).

| Setting | Default | Meaning |
|---|---|---|
| `COLD_REMOTE` | empty | SSH host for the store; empty means `COLD_DIR` is a local folder |
| `COLD_DIR` | `cold` | Store folder (relative to the remote home, or absolute) |
| `COLD_MIN_FREE_GB` | `20` | Refuse to push when the store has less free space |
| `COLD_AUTO_CAP_GB` | `50` | Most data one `cold auto --apply` run moves |
| `COLD_PROTECT` | empty | Extra paths never moved, separated by `:` |
| `COLD_DRAFTS_ROOTS` | empty | Default dirs for `cold drafts`, separated by `:` |
| `COLD_DRAFTS_NAME` | `drafts` | Folder name `cold drafts` looks for |
| `COLD_DRAFTS_KEEP` | `3` | Versions kept on the SSD per drafts folder |
| `COLD_DRAFTS_DIR` | `$COLD_DIR/drafts` | Where drafts go in the store |
| `COLD_RULES` | `~/.config/cold/rules` | The rules file for `cold auto` |
| `COLD_CONFIG` | `~/.config/cold/config` | The config file itself |
| `COLD_MANIFEST` | `~/.local/share/cold/manifest.tsv` | The move log |

## What cold does not do

- It never deletes anything from the store. Clean the store up yourself when you decide something can go.
- It is not a backup. A cold copy is the only copy once the local one is removed, so use a store you trust, and
  back the store up if the data matters.

## Tests

```sh
bash tests/run.sh
```

The suite runs in a throwaway temp folder with a local store and checks pushing, fetching, every refusal, the
rules and the drafts.

## License

MIT
