"""This fork's build: the original addon's latest release with the double tap
merged in, tested and packaged. Run by .github/workflows/doubletap.yml.

    python tools/doubletap_build.py version     the version to build, "1.30.0-doubletap.r3"
    python tools/doubletap_build.py similar     what the original's release adds that looks like a double tap
    python tools/doubletap_build.py merge       the original's release merged in the working tree
    python tools/doubletap_build.py package V   dist/: the zip of version V, release.json, notes.md

The TOC's version and CHANGELOG.md stay the original's in this repository (they
would conflict at each of its releases): the version is written in the zip only.
"""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UPSTREAM = "https://github.com/moust4ki/EasyControllerWowForever"
REFS = "refs/upstream-tags/"
TOC = ROOT / "EasyController.toc"
# A double tap of its own in the original: its words, in code or in the changelog
SIMILAR = re.compile(r"double[-_ ]?(tap|press|pull|click|push)|(tap|press|pull|push)(s|ed|ing)?[^.]{0,30} twice"
                     r"|twice in a row|\b(LT|L2)[ ,+x]*(LT|L2)\b|\b(RT|R2)[ ,+x]*(RT|R2)\b", re.I)


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, text=True, capture_output=True).stdout.strip()


def latest():
    """The original's newest stable tag: "v1.30.0"."""
    git("fetch", "--no-tags", "--force", UPSTREAM, f"refs/tags/*:{REFS}*")
    tags = git("for-each-ref", "--format=%(refname)", REFS).splitlines()
    stable = [t[len(REFS):] for t in tags if re.fullmatch(r"v\d+\.\d+\.\d+", t[len(REFS):])]
    if not stable:
        sys.exit("No release tag in the original")
    return max(stable, key=lambda t: [int(n) for n in t[1:].split(".")])


def version():
    """The original's version, and how many commits of ours are on it."""
    tag = latest()
    ours = git("rev-list", "--count", "--no-merges", "HEAD", f"^{REFS}{tag}",
               "--", ".", ":(exclude).github", ":(exclude)tools")
    return f"{tag[1:]}-doubletap.r{ours}"


def similar():
    """Lines the original added since the release merged here (none: "")."""
    tag = REFS + latest()
    base = git("merge-base", "HEAD", tag)
    found, name = [], ""
    for line in git("diff", "-U0", "--no-color", base, tag, "--", "*.lua", "*.md", "*.xml").splitlines():
        if line.startswith("+++ "):
            name = line[6:]
        elif line.startswith("+") and SIMILAR.search(line):
            found.append(f"{name}: {line[1:].strip()[:200]}")
    return "\n".join(found[:20])


def merge():
    tag = latest()
    result = subprocess.run(["git", "-c", "user.name=build", "-c", "user.email=build@localhost",
                             "merge", "--no-edit", f"{REFS}{tag}"], cwd=ROOT)
    if result.returncode:
        print("Conflicts:\n" + git("diff", "--name-only", "--diff-filter=U"))
        sys.exit(f"The original's {tag} changes the same code as the double tap: to merge by hand")


def package(ver):
    toc = TOC.read_bytes().decode("utf-8")
    base = ver.split("-")[0]
    if f"## Version: {base}" not in toc:
        sys.exit(f"The TOC is not at {base}: merge first")
    # (the original's, by the TOC's version still its own)
    notes = subprocess.run([sys.executable, "tools/release.py", "notes"], cwd=ROOT, text=True,
                           encoding="utf-8", capture_output=True)
    toc = re.sub(r"## Version:[^\r\n]*", f"## Version: {ver}", toc)
    # Not CurseForge's project: its app would put the original back
    toc = re.sub(r"## X-Curse-Project-ID:[^\r\n]*\r?\n", "", toc)
    TOC.write_bytes(toc.encode("utf-8"))
    subprocess.run([sys.executable, "tools/package.py"], cwd=ROOT, check=True)
    name = f"EasyController-{ver}.zip"
    dist = ROOT / "dist"
    if not (dist / name).is_file():
        sys.exit(f"dist/{name} not made")
    interface = int(re.search(r"## Interface:\s*(\d+)", toc).group(1))
    # What addon managers read (WowUp): which game this zip is for
    (dist / "release.json").write_text(json.dumps({"releases": [{
        "name": "EasyController", "version": ver, "filename": name, "nolib": False,
        "metadata": [{"flavor": "forever", "interface": interface}]}]}, indent=2) + "\n", encoding="utf-8")
    (dist / "notes.md").write_text(
        f"[Easy Controller - Forever]({UPSTREAM}) {base} by moust4ki, with **Triggers: double tap for another "
        "page** added (Home > Gamepad, off by default). Unofficial build, tested outside the game only.\n\n"
        + (f"## The original's {base}\n\n{notes.stdout}" if notes.returncode == 0 else ""), encoding="utf-8")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "version":
        print(version())
    elif command == "similar":
        print(similar())
    elif command == "merge":
        merge()
    elif command == "package" and len(sys.argv) == 3:
        package(sys.argv[2])
    else:
        sys.exit(__doc__)
