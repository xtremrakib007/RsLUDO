"use strict";
// Looks at the live server and the website from outside, and tells the owner through a
// GitHub issue (GitHub sends it as an email). Run by .github/workflows/watch-server.yml.
// It only reads two public pages; without GITHUB_TOKEN it just prints what it would do.
const SERVER = process.env.SERVER_URL || "https://rsludo-online.xtremrakib.workers.dev";
const SITE = process.env.SITE_URL || "https://rsludo.com/";
const LABEL = "server-alert";
const BOOK = "docs/RUNBOOK.md";

/** Three tries, so one lost packet or a restart in the middle of a deploy is not an alarm. */
async function look(url, read, { fetchImpl = fetch, wait = 20_000 } = {}) {
  let problem = "";
  for (let i = 0; i < 3; i++) {
    if (i) await new Promise((done) => setTimeout(done, wait));
    try {
      const res = await fetchImpl(url, { signal: AbortSignal.timeout(15_000), headers: { "user-agent": "rsludo-watch" } });
      if (res.ok) return { value: await read(res) };
      problem = "it answered with error " + res.status;
    } catch (e) { problem = e && e.name === "TimeoutError" ? "no answer within 15 seconds" : "it could not be reached"; }
  }
  return { problem };
}

/** Everything that is wrong: [{ id, text, now }]. */
function problems(server, site) {
  const out = [];
  if (server.problem) out.push({ id: "server_down", text: "The online server does not work: " + server.problem + ".", now: true });
  else if (!server.value || server.value.ok !== true) out.push({ id: "server_down", text: "The online server gives a wrong answer.", now: true });
  else for (const a of server.value.alerts || []) if (/^[a-z_]{1,40}$/.test(a.id)) out.push({ id: a.id, text: String(a.text).slice(0, 300), now: a.now !== false });
  if (site.problem) out.push({ id: "website_down", text: "The website does not open: " + site.problem + ".", now: true });
  return out;
}

const idsIn = (issue) => ((/<!-- ids: ([a-z_, ]*) -->/.exec(issue.body || "") || [])[1] || "").split(",").map((x) => x.trim()).filter(Boolean);
const line = (p, repo) => `- **${p.text}**${p.now ? "" : " (over now, it was within the last hour)"}\n  [What to do](https://github.com/${repo}/blob/main/${BOOK}#${p.id})`;

/** What to do with the one open issue: nothing, or { open | update | close, ... }. */
function plan(found, issue, { repo, owner, build = null }) {
  const body = (ids) => `@${owner}\n\n${found.map((p) => line(p, repo)).join("\n")}\n\nServer version: ${build || "unknown"}. This is checked about every 15 minutes, and this issue closes by itself when all is well again.\n\n<!-- ids: ${ids.join(",")} -->`;
  if (!found.length) return issue ? { close: issue.number, comment: "All is well again. Closed automatically." } : null;
  if (!issue) return found.some((p) => p.now) ? { open: { title: "Server alert: " + found[0].text.slice(0, 120), body: body(found.filter((p) => p.now).map((p) => p.id)), labels: [LABEL] } } : null;
  const known = idsIn(issue), fresh = found.filter((p) => p.now && !known.includes(p.id));
  // What is gone for an hour is taken off the list, so it is told again should it come back.
  const ids = found.filter((p) => p.now || known.includes(p.id)).map((p) => p.id);
  if (!fresh.length && known.every((id) => ids.includes(id))) return null;
  return { update: issue.number, body: body(ids), comment: fresh.length ? `@${owner} New since then:\n\n${fresh.map((p) => line(p, repo)).join("\n")}` : null };
}

/** Writes it. The comment comes before the list of what was told: better told twice than never. */
async function carryOut(todo, api) {
  if (todo.open) {
    await api("POST", "/labels", { name: LABEL, color: "b60205", description: "Written by watch-server.yml" }).catch((e) => { if (e.status !== 422) throw e; }); // 422: it is there
    await api("POST", "/issues", todo.open);
  }
  if (todo.update) {
    if (todo.comment) await api("POST", `/issues/${todo.update}/comments`, { body: todo.comment });
    await api("PATCH", "/issues/" + todo.update, { body: todo.body });
  }
  if (todo.close) { await api("POST", `/issues/${todo.close}/comments`, { body: todo.comment }); await api("PATCH", "/issues/" + todo.close, { state: "closed" }); }
}

async function main() {
  const [server, site] = await Promise.all([look(SERVER + "/health", (res) => res.json()), look(SITE, (res) => res.status)]);
  const found = problems(server, site);
  console.log(JSON.stringify({ server: server.problem || "ok", site: site.problem || "ok", found }, null, 2));
  const repo = process.env.GITHUB_REPOSITORY || "", token = repo && process.env.GITHUB_TOKEN;
  const api = async (method, path, data) => {
    const res = await fetch(`https://api.github.com/repos/${repo}${path}`, { method, body: data && JSON.stringify(data), headers: { authorization: "Bearer " + token, accept: "application/vnd.github+json", "user-agent": "rsludo-watch" } });
    if (!res.ok) throw Object.assign(Error(`GitHub answered ${res.status} to ${method} ${path}`), { status: res.status });
    return res.json();
  };
  const issue = token ? (await api("GET", `/issues?state=open&labels=${LABEL}&per_page=10`)).find((i) => !i.pull_request) || null : null;
  const todo = plan(found, issue, { repo, owner: repo.split("/")[0], build: server.value && server.value.build });
  if (!todo) return;
  if (!token) { console.log(todo); return; }
  await carryOut(todo, api);
}

if (require.main === module) main().catch((e) => { console.error(String(e.message || e)); process.exit(1); });

module.exports = { look, problems, plan, carryOut };
