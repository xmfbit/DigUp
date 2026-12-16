## DigUp CLI for Apple Silicon

Requires macOS 14 or later on an Apple Silicon Mac. Includes the standalone CLI and an optional Codex skill.
No Xcode or Swift installation is needed. The executable is ad-hoc signed and has not been notarized by Apple.
If macOS blocks the first launch because it cannot verify the developer, verify the checksum and source.
For a download you trust, open **System Settings → Privacy & Security → Open Anyway** after the blocked attempt.
See [Apple’s guidance](https://support.apple.com/en-us/102445).

### Install

Download both **digup-cli-macos-arm64.tar.gz** and **SHA256SUMS** from the same release.
In the folder containing those two files, verify the checksum before extracting.

```sh
shasum -a 256 -c SHA256SUMS &&
tar -xzf digup-cli-macos-arm64.tar.gz &&
cd digup-cli-macos-arm64 &&
mkdir -p "$HOME/.local/bin" &&
install -m 755 digup "$HOME/.local/bin/digup"
```

Add `~/.local/bin` to your PATH if needed. To install the optional skill from the extracted directory,
run the following commands and start a new Codex session. Invoke the skill with `$digup`.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
cp -R skills/digup "${CODEX_HOME:-$HOME/.codex}/skills/"
```

### Search the app's index

If DigUp has already indexed your folders, you can use them immediately. Search and status open the
database read-only. Repeat `--in` to include more folders, or omit it to search the whole index.
Use `--code` for the separate code index and `--keywords-only` to skip model loading.

```sh
digup status --in "$HOME/Documents" --json
digup search --in "$HOME/Documents" --kind doc,pdf -n 5 --json -- "travel reimbursement"
digup search --json -- 'filetype:pdf in:~/Downloads "quantization aware training"'
```

With a build that lists `filetype:` in `digup --help`, the CLI understands the same
[advanced searches](../README.md#advanced-search) as the Mac app. The outer single quotes in
the last example keep the double quotes in the query. An inline `in:` restriction intersects
with the directories supplied through `--in`, and `filetype:` intersects with `--kind`.

The database connection is read-only, but [SQLite](https://www.sqlite.org/wal.html#read_only_databases)
can create `-wal` and `-shm` files beside the database. If SQLite cannot open the index after the app quits, reopen DigUp
and keep it running while searching. Some macOS versions require the files to exist even in a writable
directory. For a standalone index, refresh it in a writable directory with the original indexing command.

### First use without the app

The archive excludes model weights and personal data. Download the models once (about 865 MB).
Choose a folder you want to index. This example keeps a separate index for the CLI.

```sh
index="$HOME/.local/share/digup-cli/index"
digup download-model
digup index --index "$index" "$HOME/Documents"
digup search --index "$index" --in "$HOME/Documents" "travel reimbursement"
```

Use the same `--index` for future queries. Run `digup index` again to refresh a standalone index.
