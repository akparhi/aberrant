// Records GitHub API responses for public pull requests into aberrant/fixtures/github/<name>/.
// Usage: bun aberrant/scripts/record-github-fixture.ts [--only <name>] [--reviews] [--check]
// `--reviews` records only reviews.json, leaving every other frozen file as it is.
// The token comes from `gh auth token`, is kept in memory and never written. Every file is scrubbed, then
// `--check` (also run after recording) fails if a token, an email or the recording user's login is found.
import { mkdir, readdir, readFile, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { parseArgs } from 'node:util';

type Target = { name: string; owner: string; repo: string; number: number; note: string };
type Recorded = { request: { method: string; path: string; query: Record<string, string> }; status: number; headers: Record<string, string>; body: unknown };

// Recorded in Nov 2026. State is frozen in the files, so a later merge upstream changes nothing here.
export const targets: Target[] = [
  { name: 'open', owner: 'ghostty-org', repo: 'ghostty', number: 15360, note: 'open, ready, with comments and checks' },
  { name: 'draft', owner: 'ghostty-org', repo: 'ghostty', number: 15326, note: 'open draft' },
  { name: 'merged', owner: 'ghostty-org', repo: 'ghostty', number: 15355, note: 'merged' },
  { name: 'large', owner: 'ghostty-org', repo: 'ghostty', number: 12726, note: '367 files in 4 pages, binary entries, whole-PR diff refused with 406' },
];

const root = join(import.meta.dir, '../fixtures/github');
const api = 'https://api.github.com';
const perPage = 100;
const maxFilePages = 4;
const keptHeaders = ['etag', 'link', 'content-type'];

const coreQuery = `query($owner: String!, $repo: String!, $number: Int!) {
  repository(owner: $owner, name: $repo) {
    squashMergeAllowed mergeCommitAllowed rebaseMergeAllowed isPrivate
    pullRequest(number: $number) {
      number title body state isDraft merged mergeable headRefName baseRefName headRefOid additions deletions changedFiles
      author { login }
      commits(last: 1) { nodes { commit { oid statusCheckRollup { state contexts(first: 50) { nodes {
        __typename
        ... on CheckRun { name status conclusion detailsUrl }
        ... on StatusContext { context state targetUrl }
      } } } } } }
      comments(first: 100) { totalCount nodes { id author { login } body createdAt } }
    }
  }
}`;

const token = (() => {
  const result = Bun.spawnSync(['gh', 'auth', 'token']);
  if (result.exitCode !== 0) throw new Error('gh auth token failed: run `gh auth login`');
  return result.stdout.toString().trim();
})();
const viewer = (() => {
  const result = Bun.spawnSync(['gh', 'api', 'user', '--jq', '.login']);
  return result.exitCode === 0 ? result.stdout.toString().trim() : '';
})();

async function call(method: string, path: string, query: Record<string, string> = {}, body?: unknown, accept = 'application/vnd.github+json', allowFailure = false): Promise<Recorded> {
  const url = new URL(api + path);
  for (const [key, value] of Object.entries(query)) url.searchParams.set(key, value);
  const response = await fetch(url, {
    method,
    headers: { authorization: `Bearer ${token}`, accept, 'user-agent': 'aberrant-fixture-recorder', 'x-github-api-version': '2022-11-28' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  const headers = Object.fromEntries(keptHeaders.flatMap(name => (response.headers.has(name) ? [[name, response.headers.get(name)!]] : [])));
  if (!response.ok && !allowFailure) throw new Error(`${method} ${url.pathname} -> ${response.status}`);
  const parsed = headers['content-type']?.includes('json') && text ? JSON.parse(text) : text;
  return { request: { method, path, query }, status: response.status, headers, body: parsed };
}

// Drops fields that identify the recording user or carry contact data, and rewrites strings that hold either.
function scrub(value: unknown): unknown {
  if (typeof value === 'string') {
    return value
      .replace(/\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/g, '[token]')
      .replace(/[\w.+-]+@[\w-]+(?:\.[\w-]+)+/g, '[email]')
      .replaceAll(viewer && viewer.length > 2 ? viewer : '\0', '[viewer]');
  }
  if (Array.isArray(value)) return value.map(scrub);
  if (value && typeof value === 'object') {
    const entries = Object.entries(value).filter(([key]) => !['email', 'viewerPermission', 'viewerCanUpdate', 'viewerCanMergeAsAdmin'].includes(key));
    return Object.fromEntries(entries.map(([key, inner]) => [key, scrub(inner)]));
  }
  return value;
}

async function write(dir: string, file: string, recorded: Recorded) {
  await writeFile(join(dir, file), JSON.stringify(scrub(recorded), null, 2) + '\n');
}

async function assertPublic({ owner, repo }: Target) {
  const repository = await call('GET', `/repos/${owner}/${repo}`);
  if ((repository.body as { private: boolean }).private) throw new Error(`${owner}/${repo} is private; refusing to record`);
}

async function record(target: Target) {
  const { owner, repo, number } = target;
  const dir = join(root, target.name);
  await rm(dir, { recursive: true, force: true });
  await mkdir(dir, { recursive: true });

  const core = await call('POST', '/graphql', {}, { query: coreQuery, variables: { owner, repo, number } });
  await write(dir, 'graphql-core.json', core);
  const pull = await call('GET', `/repos/${owner}/${repo}/pulls/${number}`);
  await write(dir, 'pull.json', pull);
  const changed = (pull.body as { changed_files: number }).changed_files;
  const pages = Math.min(Math.ceil(changed / perPage), maxFilePages);
  for (let page = 1; page <= pages; page++) {
    await write(dir, `files-page-${page}.json`, await call('GET', `/repos/${owner}/${repo}/pulls/${number}/files`, { per_page: String(perPage), page: String(page) }));
  }
  await write(dir, 'diff.json', await call('GET', `/repos/${owner}/${repo}/pulls/${number}`, {}, undefined, 'application/vnd.github.diff', true));
  await write(dir, 'issue-comments.json', await call('GET', `/repos/${owner}/${repo}/issues/${number}/comments`, { per_page: String(perPage) }));
  await recordReviews(target);
  console.log(`${target.name}: ${owner}/${repo}#${number}, ${changed} files, ${pages} file pages`);
}

async function recordReviews({ name, owner, repo, number }: Target) {
  await write(join(root, name), 'reviews.json', await call('GET', `/repos/${owner}/${repo}/pulls/${number}/reviews`, { per_page: String(perPage) }));
}

export async function check(): Promise<string[]> {
  const problems: string[] = [];
  const patterns: [string, RegExp][] = [
    ['token', /gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|bearer\s+\S{10,}/i],
    ['email', /[\w.+-]+@[\w-]+(?:\.[\w-]+)+/],
    ['authorization header', /"authorization"/i],
  ];
  if (viewer.length > 2) patterns.push(['viewer login', new RegExp(viewer.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'i')]);
  for (const name of await readdir(root).catch(() => [])) {
    for (const file of await readdir(join(root, name)).catch(() => [])) {
      const text = await readFile(join(root, name, file), 'utf8');
      for (const [label, pattern] of patterns) if (pattern.test(text)) problems.push(`${name}/${file}: ${label}`);
      if (/"private":\s*true/.test(text)) problems.push(`${name}/${file}: private repository`);
    }
  }
  return problems;
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { only: { type: 'string' }, reviews: { type: 'boolean' }, check: { type: 'boolean' } } });
  if (!values.check) {
    for (const target of targets.filter(t => !values.only || t.name === values.only)) {
      await assertPublic(target);
      await (values.reviews ? recordReviews(target) : record(target));
    }
  }
  const problems = await check();
  if (problems.length) {
    console.error(problems.join('\n'));
    process.exit(1);
  }
  console.log('scrub check: clean');
}
