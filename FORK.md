# This fork

This is a personal fork of `anomalyco/opencode`. It is used, not developed: `dev` is the latest
upstream release plus a small stack of personal desktop (Rune) features and fixes. Its only
product is the locally installed **OpenCode** app (`~/Applications/OpenCode.app`). It is a dev
build, but `fork/install.sh` gives it the regular name and icon instead of "OpenCode Dev" and the
blue dev icon; it still uses the dev build's bundle ID and profile.

This file overrides the upstream `AGENTS.md` files wherever they conflict.

## Branches and remotes

| Remote | Repo | Use |
| --- | --- | --- |
| `origin` | `anomalyco/opencode` | Upstream. Fetch only, never push. |
| `fork` | `elongl/opencode` | This fork. `dev` tracks `fork/dev`. |

- `dev` = an upstream release tag (its `release: vX.Y.Z` commit) + personal commits on top, one
  commit per feature or fix.
- Release tags are not on `origin/dev`, so find the stack from the tag:
  `git log --oneline <release-tag>..dev`.
- Commit straight to `dev` and push to `fork/dev`. No feature branches, no PRs, no upstream issues.
- Several machines share `fork/dev`, and its history gets rewritten. Before a change,
  `git fetch fork` and check `dev` is `fork/dev`. If `fork/dev` was rewritten elsewhere and `dev`
  has nothing unpushed, `git reset --hard fork/dev`.
- Fork-only files live in `FORK.md` and `fork/`, so they never conflict with upstream.
- The clone is a sparse checkout (`git sparse-checkout list`: `.github`, `fork`,
  `packages/desktop`). Stage files outside it with `git add --sparse`.

## Making a change

- One commit per feature or fix, `type(scope): summary` as usual. Every commit in
  `git log <release-tag>..dev` must be one whole change:
  - A follow-up to a change already in the stack (a fix, rename, or tweak to it) is squashed into
    that change's commit, not added as a new commit. Do this even if the commit is already pushed.
  - Two unrelated changes never share a commit; split them.
- Rewriting the stack this way needs `git push --force-with-lease fork dev`. That is allowed for
  this and for moving to a new release (below); never plain-force. Back up first with
  `git branch -f dev-before-rewrite dev` and check `git diff dev-before-rewrite dev` shows only
  the intended change.
- Verify by installing the app (below) and trying it. The upstream PR steps (guardrails, clippy,
  `bun run check`, PR template, feature flags) are not needed.

## Installing the app

Always install with:

```sh
fork/install.sh
```

Never use `apps/desktop/scripts/dev.sh`, `cargo run`, or another debug build for the installed
app. A build with debug assertions on reads a separate empty profile,
`~/Library/Application Support/rune-opencode.debug`, so settings, shortcuts, the sidebar and hidden
chats look reset, and a Playground bar appears. The real profile is
`~/Library/Application Support/rune-opencode`.

What `fork/install.sh` does:

1. Detaches itself, so a build of several minutes doesn't hold the caller's shell. Log: `$TMPDIR/opencode-fork-install.log`; a macOS notification reports the
   result. `--foreground` keeps it attached. `--when-idle` delays the relaunch until the app is
   in the background or the user has been idle for 5 minutes.
2. Builds the `release-quick` profile: optimized, a few minutes (fat-LTO `release` takes 25 to 60
   minutes and ~10 GB RAM), and never with debug assertions.
3. Backs up the profile database to `~/Library/Application Support/rune-opencode.backups`
   (last 10 kept).
4. Installs and relaunches `OpenCode.app` (quitting and trashing an old `OpenCode Dev.app`
   first), then checks the new process opened the real
   profile and fails loudly if it opened the debug one.

To restore a backup: quit the app, copy the backup over `rune-opencode/opencode.sqlite`, delete
`opencode.sqlite-wal` and `opencode.sqlite-shm` beside it, and start the app.

The OpenCode server (`opencode serve --service`) runs on its own, not under the app, so quitting
or relaunching the app doesn't stop it: sessions, including the one that ran the install, keep
running. Only restarting the server (`opencode service restart`, an upgrade, a reboot) does.

An agent that runs it from a session: afterwards, read the log's last line (`done: the app is using ...` or `FAILED: ...`).

## Moving to a new release

The goal: every machine runs the latest upstream release plus the personal commits. An automation
("Rebase OpenCode fork on new release", see [Automations](#automations)) checks every 3 hours for a
new upstream release and, when this machine isn't on it yet, asks an agent session (at most once a
day, 3 times per release) to do this. The first machine to get there rebases and pushes; the others
only take `fork/dev`.

1. Check the worktree is clean, and that `dev` is `fork/dev` (`git rev-parse dev fork/dev`, before
   fetching), so nothing local is unpushed. Otherwise stop and report.
2. `git fetch origin --tags && git fetch fork`.
3. Back up: `git branch -f dev-backup dev`, then take the fork as it is now:
   `git reset --hard fork/dev` (another machine may have pushed or rebased it; step 1 makes this
   safe).
4. If `git merge-base --is-ancestor <new-tag> dev` says `dev` already contains the release, another
   machine moved the fork: skip to step 10.
5. Find the stack's base: the newest `v*` release tag that is an ancestor of `dev`. Check
   `git log --oneline <base>..dev` lists only personal commits (no `release:` commits); otherwise
   stop and report.
6. For each personal commit, check whether the new release already does the same thing (release
   notes, `git log`/`git diff <base>..<new-tag>` on the touched files, `git cherry`). Drop those
   and say so.
7. `git rebase --onto <new-tag> <base> dev`. Keep one commit per feature. Resolve a conflict only
   when the intent is clear and the fix small; otherwise `git rebase --abort`, restore nothing else,
   and report the commit and files.
8. Build check: `cd packages/desktop && PATH="$(dirname "$(rustup which cargo)"):$PATH"
   cargo build -p opencode-desktop --profile release-quick`. On failure, fix only if small and
   clearly caused by the rebase; otherwise reset `dev` to `dev-backup` and report.
9. `git push --force-with-lease fork dev`. This force push is expected here. If it is
   rejected (another machine pushed first), reset `dev` to `dev-backup` and stop and report; the
   next attempt takes that push. Never plain-force.
10. Upgrade the background server to match, unless `opencode --version` already is the release:
    `opencode upgrade <version without v> --method curl` (without `--method` it fails with "Could
    not detect the installation method"). It installs to `~/.opencode/bin/opencode`, but the binary
    in use is `~/.local/bin/opencode`, so move it there
    (`mv ~/.opencode/bin/opencode ~/.local/bin/opencode`), delete `~/.opencode`, and check
    `opencode --version`. It takes effect after `opencode service restart`; don't restart it from a
    session.
11. Mark this machine done: update the automation named "Rebase OpenCode fork on new release" with
    state `{ "handled": "<new-tag>" }`, so it stops asking here.
12. Report: release, whether this machine rebased or took `fork/dev`, commits carried over,
    commits dropped as already upstream, conflicts and how they were resolved, build and push
    results.
13. Last: `fork/install.sh --when-idle` (reuses the step 8 build if there was one, so it only backs
    up, installs and checks; it relaunches only when the app is in the background or the user has
    been idle for 5 minutes, and not while the app is busy).

If anything fails, `dev` stays at (or goes back to) `dev-backup`, so the installed app and the
fork are untouched. The automation retries the next day.

## Automations

OpenCode keeps automations in the server's database, not in files, and only a session can create
one. So `fork/automations/` is the source of truth and an agent applies it. Each file is one
automation's Code Mode code; its header gives the name, trigger and timeout.

- **New machine:** ask an agent, in a session in `~`, to "apply the fork automations". It creates
  each one with the automation tools, from the file's code and header. Approve its permissions
  once. The session it is created from is the one it prompts, so keep it (don't archive it).
- **Already there:** an automation with the same name is updated in place (keeps its run history
  and state), not created again.
- **State is per machine.** A new one starts empty, so its first run asks the agent right away,
  which brings that machine onto the latest release and `fork/dev`.
- **Changing one:** edit the file, commit, push, then apply. Never edit the live automation only.
- No time zone is set, so each machine uses its own. Paths follow this file (`~/work/opencode`,
  `~/.local/bin/opencode`).
