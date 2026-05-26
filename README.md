# claude-skills

Personal collection of [Claude Code](https://claude.com/claude-code) skills.

## Skills

| Skill | Description |
|---|---|
| [`review-loop`](./review-loop) | Iterative Claude↔Codex review loop on uncommitted working-tree changes. Claude writes a structured review, delegates fixes to a specific Codex session, and polls until LGTM or stalemate. |

## Install

Each skill is a directory at the repo root that contains a `SKILL.md` (and any helpers it needs). Claude Code discovers skills under `~/.claude/skills/<name>/SKILL.md`, so install works by symlinking each skill directory into that location:

```bash
git clone https://github.com/beer-1/claude-skills.git ~/Workspace/claude-skills
cd ~/Workspace/claude-skills
./install.sh
```

`install.sh` is idempotent: it skips symlinks that already point to the right place and warns about conflicts instead of clobbering.

### Manual install

```bash
ln -s ~/Workspace/claude-skills/review-loop ~/.claude/skills/review-loop
```

## Layout

```
claude-skills/
├── README.md
├── install.sh
└── <skill-name>/
    ├── SKILL.md         # required — Claude Code reads this
    ├── helpers.sh       # optional shell helpers used by the skill
    └── tests/           # optional test suite
```

## Adding a new skill

1. `mkdir <skill-name>` at the repo root.
2. Write `<skill-name>/SKILL.md` with frontmatter (`name:`, `description:`).
3. Add it to the table in this README.
4. `./install.sh` to symlink it into `~/.claude/skills/`.
