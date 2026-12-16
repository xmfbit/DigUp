"""Exercise the built CLI with a temporary name-only index. No models or app data required."""
import json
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
        assert run(*query, "--in", empty) == []
        for invalid in (("--in", target), ("--in", root / "absent"), ("--in", ""), ("--inn", notes), ("-n", "-1")):
            run(*query, *invalid, fail=True)


if __name__ == "__main__":
    main()
