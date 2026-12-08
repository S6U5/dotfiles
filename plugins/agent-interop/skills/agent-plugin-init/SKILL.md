---
name: agent-plugin-init
description: Decide where a new skill or plugin has to live so that it reaches every coding agent (Claude Code, Codex, and Agent Plugins clients such as Cursor and Copilot), then create it there. Use this for any new skill or plugin — "新しいスキルを作りたい", "プラグインを追加して", "create a skill for this", "make this work in Codex too" — even when the user just says "create a skill" without mentioning portability, and even when it will never leave one repository, since the wrong location silently reaches a single tool. Use it equally when extending or migrating an existing one, as in "add a hook to this plugin", "bundle an MCP server", "両方のツールで使えるようにして", "this skill does not show up in Codex". Skip it for plugins that are deliberately single-tool, or when only the prose inside an existing SKILL.md is being edited.
---

# Where a skill or plugin has to live to reach every agent

`skills/<name>/SKILL.md` is the one file every tool reads the same way. Manifests, catalogs, hooks
and agents are all per tool. So there are two decisions, in this order: **does it leave the
repository**, and **does it need anything besides the skill**.

## 1. Does it leave the repository?

### No — a repository-local skill: no manifest, no catalog

Both tools read a skills directory straight out of the working tree — but **different** ones, and
neither reads the other's.

| | Project skills | Personal skills |
|---|---|---|
| Claude Code | `.claude/skills/<name>/SKILL.md`, in the startup directory and every parent up to the repo root | `~/.claude/skills/` |
| Codex | `.agents/skills/<name>/SKILL.md` in `$CWD`, each parent, and `$REPO_ROOT` — **and `.codex/skills/`, which works but is undocumented** | `~/.agents/skills/` |

Both follow a symlinked skill directory. Put the real directory in `.agents/skills/` — the neutral
location, owned by no tool — and let the tool-specific path be the link:

```sh
mkdir -p .agents/skills/<name> .claude/skills
ln -sfn ../../.agents/skills/<name> .claude/skills/<name>
git add .agents/skills/<name> .claude/skills/<name>
```

Keep the link relative; an absolute one breaks on every other machine. **Commit it.** An ignored
symlink is a skill that silently exists for one tool only, and the machine that authored it is the
one place that never notices. Claude Code loads a target reachable from two locations only once, so
nothing is read twice.

Check both failure directions before committing:

- a real directory at `.claude/skills/<name>` — reaches Claude Code alone. **Claude Code's
  `skill-creator` writes there**, so a skill authored with it starts in this state. Move it and link
  it back as part of finishing, not later.
- `.agents/skills/<name>` with no symlink beside it — reaches Codex alone.

Two other layouts reach both tools today, and are still the wrong choice. Anchoring the real
directory in `.codex/skills/` says Codex is the home tool — odd for a third tool to arrive into —
and rests on the undocumented half of Codex's behaviour. A plain `skills/` at the root with two
links costs a second link forever, because the real directory sits where no tool looks.

Write the `SKILL.md` (frontmatter rules below), and **stop here**. Manifests and catalog entries buy
distribution and nothing else; a skill that never leaves pays their maintenance for no return.

### Yes — a plugin

## 2. The plugin shape that reaches every tool

```
plugins/<name>/
├── plugin.json                    ← standard: Codex 0.147+, Cursor, Copilot CLI/VS Code, Antigravity (confirmed); other conformant clients
├── .claude-plugin/plugin.json     ← Claude Code
├── .codex-plugin/plugin.json      ← Codex UI metadata (interface); also the manifest for Codex before 0.147
├── README.md
└── skills/<skill>/
    ├── SKILL.md                   ← the single real artifact; every tool reads this file
    └── agents/openai.yaml         ← Codex / ChatGPT UI metadata (optional)
```

Two standards are in play. **Agent Skills** (agentskills.io) covers a single skill: `SKILL.md`, with
client-specific settings in **sidecar files** such as Codex's `agents/openai.yaml`. **Agent Plugins
1.0** (agent-plugins.org) covers packaging: `plugin.json`, `skills/`, `mcp.json`,
`com.<reverse-domain>/`. Hooks, agents and rules fall outside both; each tool decides those alone.

**Claude Code does not read the root `plugin.json`; Codex does, but only for part of what it
needs.** Claude Code reads `.claude-plugin/plugin.json` alone. Codex (0.147.0 and later) reads the
root manifest *first* whenever its `$schema` points at agent-plugins.org, takes `name`, `version`,
`description` and the default `skills/` from it, and then applies `.codex-plugin/plugin.json` on top
only for its `interface` (plus `apps` / `hooks`). Cursor, Copilot CLI / VS Code and Antigravity read
the root manifest too.

So three manifests is not duplication — each is read by a different tool, and collapsing any two
silently drops that tool's metadata. Three rules keep them working:

- **Keep `name`, `version` and `description` in step across all three.** Codex shows the root
  manifest's values, older Codex the `.codex-plugin/` ones.
- **Keep the root `$schema` at `https://agent-plugins.org/schemas/1.0.0/plugin.schema.json`.** Codex
  rejects any other agent-plugins.org version, including the 1.1.0 working draft.
- **Keep the root `plugin.json` a regular file.** Codex treats a symlinked one as no manifest at all.

**The condition for all of this is keeping the payload inside `skills/`.** Hold that, and new tools
become reachable without restructuring.

### Steps

1. Pick a name — check it against built-in commands and existing skills first. Plugin and skill
   names become slash commands, and nothing documents a custom skill taking over a built-in such as
   `/init`.
2. Lay out the shape above.
3. Write the three manifests, with `name`, `version` and `description` identical.
4. Write `skills/<skill>/SKILL.md` (frontmatter rules below). Add `agents/openai.yaml` if Codex
   presentation matters.
5. Add an entry to each catalog the plugin should appear in.
6. Verify, with every target tool, before calling it done.

### Verify instead of assuming

```sh
claude plugin validate ./plugins/<name>
# "Validating plugin manifest: ..." → the manifest is being read
# "Validating components in: ..."   → it is not (only skills/ is being seen)

# Codex ships its own validator inside its bundled plugin-creator skill, and it is
# the stricter of the two — manifest fields, agents/openai.yaml, and frontmatter.
python3 ~/.codex/skills/.system/plugin-creator/scripts/validate_plugin.py ./plugins/<name>

claude --plugin-dir ./plugins/<name> -p "list the available skill names"
# A name different from the manifest's `name` means that manifest was not read
```

Both validators must pass, and **a green from one says nothing about the other**: Claude Code
accepts frontmatter that is not valid YAML, Codex rejects the file. A plugin listed by
`codex plugin list` only proves the catalog points at it; whether its skills load is a separate
question that only installing it answers. If a tool is not installed here, say which check was not
run rather than reporting it as passed.

## Writing the SKILL.md (both cases)

**Frontmatter is YAML, not free text.** A long `description` is the easiest place to break it: a
plain scalar containing `: ` is a parse error that Claude Code tolerates and Codex does not.

**Frontmatter has six fields, and a seventh costs a distribution path.** The Agent Skills spec
defines exactly `name`, `description`, `license`, `compatibility`, `metadata`, `allowed-tools`; only
the first two are required. Every path accepts all six. Claude Code's CLI accepts a dozen more —
`when_to_use`, `argument-hint`, `arguments`, `model`, `effort`, `context`, `agent`, `background`,
`hooks`, `paths`, `shell`, `disallowed-tools`, `disable-model-invocation`, `user-invocable` — and
these are **not** "ignored where unsupported": claude.ai uploads, the Skills API and
`package_skill.py` reject any of them outright (`Unexpected key(s) in SKILL.md frontmatter`). Codex
ignores keys it does not know, except `disable-model-invocation`, which must be absent or `false` in
a bundled plugin. So stay on the six, and add a seventh only when the behaviour is genuinely needed
and the skill is not meant to travel. Anything that can be said in the body instead should be.

**Every "when to use" cue belongs in the `description`.** The body is read only *after* the skill
has fired, so a "When to use this skill" section there can never influence whether it fires.

**`metadata` is the trap inside the safe set.** It is a free-form map, so the same key can mean
different things in different tools — Codex reads `metadata.short-description`, Claude Code acts on
nothing in it. Namespace your keys, and never reuse a frontmatter field name as one.

**A key that does nothing looks identical to a key that works.** `tools` is a subagent field; the
skill field is `allowed-tools`. A key borrowed from a neighbouring format is inert, not rejected.

**Keep personal context out.** A SKILL.md is a prompt, so the author's situation leaks in easily —
real project names, paths, employer — usually inside a sentence written as "a helpful concrete
example". Re-read the whole file before committing to a public repository: hooks and gitleaks catch
credential patterns only.

## 3. When it needs more than a skill

Work down the list; do not drop to a lower level while a higher one still works.

1. **Ask whether `skills/` can express it.** Most urges to add a hook, a command or a dedicated
   agent are satisfied by the `description` and the body instead. "Always lint after editing"
   genuinely needs a hook; "how to run the linter and when it matters" is just a skill. Separate
   *enforcement* from *instruction*.
2. **Check whether the standard manifest holds it.** `plugin.json` is `additionalProperties: false`.
   Required: `$schema`, `name` (lowercase alphanumerics, dots, hyphens; 1–64 chars). Optional:
   `version`, `description`, `author`, `homepage`, `repository`, `license`, `keywords`,
   `extensions`. Anything else goes under `extensions`, keyed by reverse domain.
3. **Drop it into a tool-specific location** — and decide at the same time which other tools'
   catalogs the plugin stays out of. Portability stops at this level, so reaching it is a signal to
   re-check step 1. **Read `references/tool-differences.md` before writing anything here**: hooks,
   MCP and agents each differ between tools in ways that fail silently (variable names, tool names
   in matchers, file formats).

**No `.md` outside what the standards cover: do not create `agents/`, `commands/` or `rules/`.** A
subagent placed there reaches Claude Code only — Codex cannot register agents bundled in a plugin at
all, and its own format is TOML, so no single file serves both. Tools also select files in these
directories by extension without validating contents, so a foreign `.md` gets adopted silently while
`validate` only warns. Express the behaviour as a skill; if it genuinely needs enforcement, keep the
definition in `com.<reverse-domain>/` and document the manual install.

**Split plugins by what you would turn off.** Plugin-provided skills can only be disabled *per
plugin* ("Plugin skills are not affected by `skillOverrides`"), so splitting wrong means silencing
one unwanted skill takes down the wanted ones beside it.

## Migrating or tidying an existing one

Same decisions in reverse. Measure first, then compare against the current layout: a manifest
nothing reads is dead weight, a manifest a tool now expects is a gap. Change one thing at a time and
re-check.

**Fewer files — or fewer words — is not the goal.** Decide by **whether anything reads it**. A file
nothing reads is noise; a file something reads but you removed is a feature that silently
disappeared. The same holds inside a SKILL.md: wording that looks redundant can be what makes the
model recall an option in the moment, so trim prose only against a before/after comparison of what
the skill produces, never on the assumption that the model already knows.

**Absence is not evidence.** Another repository having a file tells you a tool needs it; that file
being *missing* tells you nothing — the plugin may simply not target that tool. And when a tool's
guide and its implementation disagree, the implementation decides what loads.

---

Everything needed to decide is above; open these only in the cases named.

- `references/tool-differences.md` — per-tool layout, hooks, MCP, agents, catalogs, `openai.yaml`,
  and the full frontmatter matrix. Open it at step 3 of "When it needs more than a skill", when
  **adding support for a new tool**, when **you need a field the six do not cover**, or when **you
  suspect a name collision**.
- `references/measurements.md` — the measurements behind every claim above, with the dates and tool
  versions they were taken against, and the cases where an earlier conclusion was wrong. Open it
  when **the approach is challenged**, and **re-run its checks when a spec or tool version changes**
  before trusting anything here.
