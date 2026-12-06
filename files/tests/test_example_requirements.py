from pathlib import Path

REQUIREMENTS = (
    Path(__file__).parent.parent.parent / "examples" / "minimal" / "requirements.txt"
)


def entries():
    """Requirement lines with their continuations joined, comments dropped."""
    lines = [
        line
        for line in REQUIREMENTS.read_text().splitlines()
        if not line.lstrip().startswith("#")
    ]
    return "\n".join(lines).replace("\\\n", " ").split("\n")


def test_every_example_requirement_is_pinned_and_hashed():
    """relay-sync.sh installs with --require-hashes."""
    found = [entry for entry in entries() if entry.strip()]
    assert found
    assert [e for e in found if "==" not in e or "--hash=sha256:" not in e] == []
