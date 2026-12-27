// Automation "Rebase OpenCode fork on new release". See FORK.md, "Automations".
// trigger: { type: "cron", cron: "0 */3 * * *" } (no tz, so the machine's zone), timeout: "2 minutes".
// This whole file is the automation's Code Mode code.
//
// Per machine: state.handled is the last release this machine is on. The agent sets it when it
// finishes, since only it can see the machine. Whether fork/dev already has the release (another
// machine moved it) is for the agent to check; this only decides when to ask.
const H = { "User-Agent": "release-check", "Accept": "application/vnd.github+json" };
const res = await fetch("https://api.github.com/repos/anomalyco/opencode/releases?per_page=50", { headers: H });
if (!res.ok) throw new Error("GitHub releases API returned " + res.status);
const rel = (await res.json()).find((x) => !x.draft && !x.prerelease && /^v\d+\.\d+\.\d+$/.test(x.tag_name));
if (!rel) return { state };
const tag = rel.tag_name;
if (state && state.handled === tag) {
  console.log("this machine is on " + tag);
  return { state };
}
const s = state && state.tag === tag ? state : { ...state, tag, attempts: 0, lastSent: undefined, gaveUp: undefined };
// One attempt per day per release, at most 3.
if (s.lastSent && now - s.lastSent < 20 * 3600e3) {
  console.log("waiting on attempt " + s.attempts + " for " + tag);
  return { state: s };
}
if (s.attempts >= 3) {
  if (s.gaveUp) return { state: s };
  return {
    state: { ...s, gaveUp: true },
    send: { prompt: "Automation: moving this machine's OpenCode fork (~/work/opencode) onto upstream release " + tag + " failed 3 times, so there will be no more automatic attempts for this release (the next release starts over). Tell the user briefly, with the reasons from the earlier attempts' reports if known." },
  };
}
const attempt = s.attempts + 1;
return {
  state: { ...s, attempts: attempt, lastSent: now },
  send: { prompt: [
    "Automation: upstream OpenCode released " + tag + " (" + rel.html_url + "), and this machine isn't on it yet (attempt " + attempt + " of 3).",
    "",
    "Move this machine onto it: in ~/work/opencode, read FORK.md and follow its 'Moving to a new release' steps exactly, with <new-tag> = " + tag + ". FORK.md is the source of truth; these are its key rules:",
    "- Worktree not clean, or local dev has commits fork/dev doesn't: stop and report.",
    "- If fork/dev already contains the release (another machine moved it), take fork/dev as is: no rebase, no push.",
    "- Back up first (git branch -f dev-backup dev). On any failure, leave dev at dev-backup, so the installed app and the fork stay as they were.",
    "- Push only with git push --force-with-lease fork dev; if rejected, stop and report. Never plain-force.",
    "- When everything before the install worked, mark this machine done: update the automation named \"Rebase OpenCode fork on new release\" (automation tools) with state { handled: \"" + tag + "\" }.",
    "- Report to the user (a short list) BEFORE installing. Then, as the very last action, run fork/install.sh --when-idle. Never use dev.sh or a debug build: they open an empty profile. The install relaunches only the app; the server and this session keep running.",
  ].join("\n") },
};
