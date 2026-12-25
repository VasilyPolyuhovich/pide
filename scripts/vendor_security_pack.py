#!/usr/bin/env python3
"""Vendor the security pack (skills and subagents) from wshobson/agents.

Usage (maintainers, after reviewing the new upstream content):

    gh api repos/wshobson/agents/tarball/<commit> > src.tgz && tar xzf src.tgz
    python3 -I scripts/vendor_security_pack.py <extracted-dir> <commit> "<reviewer note>"

Skills are copied byte for byte. Agents keep their system prompt byte for
byte; only the frontmatter changes for pi-subagents: the Claude Code `model`
is dropped (agents use pide's active model), names lose plugin prefixes, and
a strict tool allowlist is added. Every output file and its upstream source
are recorded with SHA-256 in security/vendored-content.json, which
scripts/check-vendored.sh verifies in CI.
"""
import datetime
import hashlib
import json
import os
import re
import shutil
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE_REPO = "github.com/wshobson/agents"
LICENSE = "MIT"

SKILLS = [
    "reverse-engineering/skills/anti-reversing-techniques",
    "reverse-engineering/skills/binary-analysis-patterns",
    "reverse-engineering/skills/memory-forensics",
    "reverse-engineering/skills/protocol-reverse-engineering",
    "security-scanning/skills/attack-tree-construction",
    "security-scanning/skills/sast-configuration",
    "security-scanning/skills/security-requirement-extraction",
    "security-scanning/skills/stride-analysis-patterns",
    "security-scanning/skills/threat-mitigation-mapping",
    "incident-response/skills/connectivity-triage",
    "incident-response/skills/incident-runbook-templates",
    "incident-response/skills/postmortem-writing",
    "cloud-infrastructure/skills/mtls-configuration",
]

# source path -> (pide name, tool allowlist)
ANALYST_TOOLS = "read, grep, find, ls, bash"
AGENTS = {
    "reverse-engineering/agents/malware-analyst.md": ("malware-analyst", ANALYST_TOOLS),
    "reverse-engineering/agents/reverse-engineer.md": ("reverse-engineer", ANALYST_TOOLS),
    "reverse-engineering/agents/firmware-analyst.md": ("firmware-analyst", ANALYST_TOOLS),
    "security-scanning/agents/security-auditor.md": ("security-auditor", ANALYST_TOOLS),
    "security-scanning/agents/threat-modeling-expert.md": ("threat-modeling-expert", ANALYST_TOOLS),
    "incident-response/agents/incident-responder.md": ("incident-responder", ANALYST_TOOLS),
    "cloud-infrastructure/agents/network-engineer.md": ("network-engineer", ANALYST_TOOLS),
}

SKILLS_OUT = os.path.join(REPO, "skills", "security")
AGENTS_OUT = os.path.join(REPO, "agents", "security")
LOCK = os.path.join(REPO, "security", "vendored-content.json")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def rel(path):
    return os.path.relpath(path, REPO)


def safe_read(path, root):
    """Bytes of a regular file inside root; symlinks and anything else stop."""
    if os.path.islink(path) or not os.path.isfile(path):
        sys.exit(f"not a regular file (symlink or special): {path}")
    real, top = os.path.realpath(path), os.path.realpath(root)
    if os.path.commonpath([real, top]) != top:
        sys.exit(f"outside the source tree: {path}")
    with open(path, "rb") as fh:
        return fh.read()


def collect(src, plugins):
    """Read every input first, so a bad source changes nothing in the repo."""
    skills, agents = {}, {}
    for s in SKILLS:
        sdir = os.path.join(plugins, s)
        if os.path.islink(sdir) or not os.path.isdir(sdir):
            sys.exit(f"not a directory: {s}")
        items = []
        for d, dirs, fs in os.walk(sdir):
            for x in dirs:
                if os.path.islink(os.path.join(d, x)):
                    sys.exit(f"symlinked directory: {os.path.join(d, x)}")
            for f in sorted(fs):
                p = os.path.join(d, f)
                items.append((os.path.relpath(p, sdir), "plugins/" + os.path.relpath(p, plugins), safe_read(p, src)))
        skills[s] = items
    for s in AGENTS:
        agents[s] = safe_read(os.path.join(plugins, s), src)
    return skills, agents, safe_read(os.path.join(src, "LICENSE"), src)


def convert_agent(text, name, tools):
    m = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not m:
        sys.exit(f"agent without frontmatter: {name}")
    fields = {}
    for line in m.group(1).splitlines():
        k, _, v = line.partition(":")
        fields[k.strip()] = v.strip()
    desc = fields.get("description")
    if not desc:
        sys.exit(f"agent without description: {name}")
    front = f"---\nname: {name}\ndescription: {desc}\ntools: {tools}\n---\n"
    return front + text[m.end():]


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    src, commit, note = sys.argv[1], sys.argv[2], sys.argv[3]
    plugins = os.path.join(src, "plugins")
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        sys.exit("commit must be a full 40-character SHA")
    files = []
    skills, agents, lic = collect(src, plugins)

    for d in (SKILLS_OUT, AGENTS_OUT):
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)

    for s, items in skills.items():
        name = os.path.basename(s)
        head = dict((r, data) for r, _, data in items).get("SKILL.md", b"").decode("utf-8")
        if not re.search(rf"^name: {re.escape(name)}$", head, re.M):
            sys.exit(f"{s}: frontmatter name does not match the directory")
        for r, source, data in items:
            out = os.path.join(SKILLS_OUT, name, r)
            os.makedirs(os.path.dirname(out), exist_ok=True)
            with open(out, "wb") as fh:
                fh.write(data)
            files.append({"path": rel(out), "source": source, "sourceSha256": sha256(data),
                          "sha256": sha256(data), "transform": "verbatim"})

    for s, (name, tools) in AGENTS.items():
        data = agents[s]
        conv = convert_agent(data.decode("utf-8"), name, tools).encode("utf-8")
        out = os.path.join(AGENTS_OUT, name + ".md")
        with open(out, "wb") as fh:
            fh.write(conv)
        files.append({"path": rel(out), "source": "plugins/" + s, "sourceSha256": sha256(data),
                      "sha256": sha256(conv),
                      "transform": "frontmatter for pi-subagents: name, description, tools; model dropped; body verbatim"})

    for d in (SKILLS_OUT, AGENTS_OUT):
        out = os.path.join(d, "LICENSE-wshobson-agents")
        with open(out, "wb") as fh:
            fh.write(lic)
        files.append({"path": rel(out), "source": "LICENSE", "sourceSha256": sha256(lic),
                      "sha256": sha256(lic), "transform": "verbatim"})

    lock = {
        "source": SOURCE_REPO,
        "commit": commit,
        "license": LICENSE,
        "reviewed": datetime.date.today().isoformat(),
        "reviewerNote": note,
        "files": sorted(files, key=lambda f: f["path"]),
    }
    with open(LOCK, "w", encoding="utf-8") as fh:
        json.dump(lock, fh, indent=2)
        fh.write("\n")
    print(f"vendored {len(files)} files from {SOURCE_REPO}@{commit[:12]}")


if __name__ == "__main__":
    main()
