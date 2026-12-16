"""Exercise the built CLI with a temporary name-only index. No models or app data required."""
import json
import os
import sqlite3
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    cli = Path(sys.argv[1] if len(sys.argv) > 1 else ".build/release/digup").resolve()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        index = root / "index"
        notes = root / "meeting notes"
        other = root / "meeting notes-old"
        empty = root / "empty"
        target = notes / "subfolder" / "invoice.md"
        for directory in (target.parent, other, empty):
            directory.mkdir(parents=True)
        for document in (target, other / "invoice.md"):
            document.write_text("Example")

        def run(*args, fail=False):
            proc = subprocess.run([cli, *args, "--index", index], capture_output=True, text=True, timeout=30)
            if fail:
                assert proc.returncode != 0 and proc.stderr and not proc.stdout, proc
                return proc.stderr
            else:
                assert proc.returncode == 0, proc.stderr
                if "--json" in args:
                    return json.loads(proc.stdout)

        run("status", "--json", fail=True)
        assert not index.exists()
        run("index", notes, other, "--limit", "0")
        state = run("status", "--json", "--in", notes)
        assert state["files"] == state["by_kind_and_state"]["doc"]["pending"] == 1
        query = ("search", "invoice", "--keywords-only", "--json")
        hits = run(*query, "--in", notes, "--kind", "doc", "-n", "1")
        assert [Path(hit["path"]).resolve() for hit in hits] == [target]
        assert len(run(*query, "--in", notes, "--in", other)) == 2
        assert len(run(*query)) == 2
        def advanced(text, *args):
            return run("search", "--keywords-only", "--json", *args, text)

        filtered = advanced(f'filetype:MD in:"{notes}" "invoice"')
        assert [Path(hit["path"]).resolve() for hit in filtered] == [target]
        assert advanced('"invoice" filetype:pdf') == []
        assert advanced(f'in:"{other}" "invoice"', "--in", notes) == []
        assert advanced('"invoices"') == []
        assert len(advanced("filetype:md")) == 2
        assert run(*query, "--in", empty) == []
        for invalid in (("--in", target), ("--in", root / "absent"), ("--in", ""), ("--inn", notes), ("-n", "-1")):
            run(*query, *invalid, fail=True)

        # A clean shutdown removes the WAL files. An unprivileged reader cannot recreate them here.
        database = index / "index.sqlite"
        if os.name == "posix" and os.geteuid() != 0:
            writer = sqlite3.connect(database)
            try:
                writer.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchone()
            finally:
                writer.close()
            assert not Path(str(database) + "-wal").exists()
            mode = index.stat().st_mode
            try:
                index.chmod(0o555)
                for args in [("status", "--json"), ("search", "invoice", "--keywords-only", "--json")]:
                    error = run(*args, fail=True)
                    assert "keep DigUp running" in error and "-wal" in error, error
            finally:
                index.chmod(mode)
        # Keeping the writer open also works on macOS versions whose read-only connection never creates a WAL.
        db = sqlite3.connect(database)
        try:
            db.execute("SELECT COUNT(*) FROM files").fetchone()
            assert run("status", "--json")["files"] == 2
            for version, advice in [(1, "migrate"), (999, "update the CLI")]:
                db.execute(f"PRAGMA user_version = {version}")
                assert advice in run("status", "--json", fail=True)
                assert db.execute("PRAGMA user_version").fetchone() == (version,)
        finally:
            db.close()


if __name__ == "__main__":
    main()
