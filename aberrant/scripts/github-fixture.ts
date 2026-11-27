// A local stand-in for the GitHub API, built from the recordings in aberrant/fixtures/github/.
// Usage: bun aberrant/scripts/github-fixture.ts [--port <n>]. The first stdout line is the base URL for ABERRANT_GITHUB_API.
// Control endpoints, for scenarios that run the server as a subprocess:
//   GET  /_fixture/mutations  every non-read request received, in order, with the status it got
//   GET  /_fixture/misses     reads that matched no recording
//   POST /_fixture/advance    {"pr": "open" | "owner/repo#123", "sha"?: "..."} moves that PR's head to a new SHA
//   POST /_fixture/reset      restores every PR from disk and clears both logs
import { createHash } from 'node:crypto';
import { readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { parseArgs } from 'node:util';

type Json = any;
type Recorded = { request: { method: string; path: string; query: Record<string, string> }; status: number; headers: Record<string, string>; body: Json };

type PullRequest = {
  name: string;
  owner: string;
  repo: string;
  repoId: number;
  number: number;
  pull: Recorded;
  core: Recorded;
  diff: Recorded;
  filePages: Recorded[];
  comments: Recorded;
  reviews: Recorded;
};

export type Mutation = { seq: number; method: string; path: string; query: Record<string, string>; body: Json; status: number };
export type Miss = { method: string; path: string; query: Record<string, string> };

export type FixtureServer = {
  url: string;
  mutations: Mutation[];
  misses: Miss[];
  advanceHead(pr: string, sha?: string): { pr: string; before: string; after: string };
  reset(): void;
  stop(): void;
};

const fixturesRoot = join(import.meta.dir, '../fixtures/github');
const recordedOrigin = 'https://api.github.com';

async function loadPullRequests(root: string): Promise<PullRequest[]> {
  const read = async (dir: string, file: string): Promise<Recorded> => Bun.file(join(root, dir, file)).json();
  const loaded: PullRequest[] = [];
  for (const name of (await readdir(root)).sort()) {
    const files = await readdir(join(root, name));
    const pagesOnDisk = files.filter(file => /^files-page-\d+\.json$/.test(file)).length;
    const pull = await read(name, 'pull.json');
    loaded.push({
      name,
      owner: pull.body.base.repo.owner.login,
      repo: pull.body.base.repo.name,
      repoId: pull.body.base.repo.id,
      number: pull.body.number,
      pull,
      core: await read(name, 'graphql-core.json'),
      diff: await read(name, 'diff.json'),
      filePages: await Promise.all(Array.from({ length: pagesOnDisk }, (_, index) => read(name, `files-page-${index + 1}.json`))),
      comments: await read(name, 'issue-comments.json'),
      reviews: await read(name, 'reviews.json'),
    });
  }
  return loaded;
}

function etagOf(body: Json): string {
  const text = typeof body === 'string' ? body : JSON.stringify(body);
  return `W/"${createHash('sha256').update(text).digest('hex')}"`;
}

// GitHub compares weakly, so W/"x" matches "x".
function matchesIfNoneMatch(header: string | null, etag: string): boolean {
  if (!header) return false;
  const bare = (tag: string) => tag.trim().replace(/^W\//, '');
  return header.split(',').some(tag => tag.trim() === '*' || bare(tag) === bare(etag));
}

function json(status: number, body: Json, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json; charset=utf-8', ...headers } });
}

const notFound = () => json(404, { message: 'Not Found', documentation_url: 'https://docs.github.com/rest' });
const now = () => new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');

export async function startFixtureServer(options: { port?: number; root?: string } = {}): Promise<FixtureServer> {
  const pristine = await loadPullRequests(options.root ?? fixturesRoot);
  let pulls: PullRequest[] = structuredClone(pristine);
  const mutations: Mutation[] = [];
  const misses: Miss[] = [];
  let nextId = 9_000_000_000;

  const find = (owner: string, repo: string, number: number) =>
    pulls.find(pr => pr.owner.toLowerCase() === owner.toLowerCase() && pr.repo.toLowerCase() === repo.toLowerCase() && pr.number === number);
  const byRepoId = (repoId: number, number: number) => pulls.find(pr => pr.repoId === repoId && pr.number === number);
  const byNodeId = (id: string) => pulls.find(pr => pr.pull.body.node_id === id);
  const corePull = (pr: PullRequest) => pr.core.body.data.repository.pullRequest;

  function resolve(selector: string): PullRequest {
    const match = /^([^/]+)\/([^#]+)#(\d+)$/.exec(selector);
    const pr = match ? find(match[1], match[2], Number(match[3])) : pulls.find(candidate => candidate.name === selector);
    if (!pr) throw new Error(`no fixture pull request "${selector}"; known: ${pulls.map(p => p.name).join(', ')}`);
    return pr;
  }

  function advanceHead(selector: string, sha?: string) {
    const pr = resolve(selector);
    const before: string = pr.pull.body.head.sha;
    const after = sha ?? createHash('sha1').update(`${before}:advanced`).digest('hex');
    pr.pull.body.head.sha = after;
    pr.pull.body.updated_at = now();
    corePull(pr).headRefOid = after;
    for (const node of corePull(pr).commits?.nodes ?? []) node.commit.oid = after;
    return { pr: pr.name, before, after };
  }

  function reset() {
    pulls = structuredClone(pristine);
    mutations.length = 0;
    misses.length = 0;
  }

  // Recorded link headers point at api.github.com/repositories/<id>/...; both forms route here.
  const rewriteLink = (link: string, origin: string) => link.replaceAll(recordedOrigin, origin);

  function serveRecorded(recorded: Recorded, request: Request, origin: string): Response {
    const headers: Record<string, string> = {};
    if (recorded.headers['content-type']) headers['content-type'] = recorded.headers['content-type'];
    if (recorded.headers.link) headers.link = rewriteLink(recorded.headers.link, origin);
    if (recorded.status >= 300) return new Response(typeof recorded.body === 'string' ? recorded.body : JSON.stringify(recorded.body), { status: recorded.status, headers });
    const etag = etagOf(recorded.body);
    headers.etag = etag;
    if (matchesIfNoneMatch(request.headers.get('if-none-match'), etag)) return new Response(null, { status: 304, headers: { etag } });
    const text = typeof recorded.body === 'string' ? recorded.body : JSON.stringify(recorded.body);
    return new Response(text, { status: recorded.status, headers });
  }

  function read(request: Request, segments: string[], query: Record<string, string>, origin: string): Response | undefined {
    let pr: PullRequest | undefined;
    let rest: string[];
    if (segments[0] === 'repos' && segments.length >= 5) {
      pr = find(segments[1], segments[2], Number(segments[4]));
      rest = [segments[3], ...segments.slice(5)];
    } else if (segments[0] === 'repositories' && segments.length >= 4) {
      pr = byRepoId(Number(segments[1]), Number(segments[3]));
      rest = [segments[2], ...segments.slice(4)];
    } else if (segments[0] === 'repos' && segments.length === 4 && segments[3] === 'pulls') {
      return listByHead(segments[1], segments[2], query, request);
    } else {
      return undefined;
    }
    if (!pr) return undefined;
    const route = rest.join('/');
    if (route === 'pulls') {
      const wantsDiff = (request.headers.get('accept') ?? '').includes('diff');
      return serveRecorded(wantsDiff ? pr.diff : pr.pull, request, origin);
    }
    if (route === 'pulls/files') {
      const page = Number(query.page ?? '1');
      const recorded = pr.filePages[page - 1];
      return recorded ? serveRecorded(recorded, request, origin) : json(200, []);
    }
    if (route === 'issues/comments') return serveRecorded(pr.comments, request, origin);
    if (route === 'pulls/reviews') return serveRecorded(pr.reviews, request, origin);
    return undefined;
  }

  function listByHead(owner: string, repo: string, query: Record<string, string>, request: Request): Response {
    const state = query.state ?? 'open';
    const [, branch] = (query.head ?? '').split(':');
    const matches = pulls
      .filter(pr => pr.owner.toLowerCase() === owner.toLowerCase() && pr.repo.toLowerCase() === repo.toLowerCase())
      .filter(pr => !query.head || pr.pull.body.head.ref === (branch ?? query.head))
      .filter(pr => state === 'all' || pr.pull.body.state === state)
      .map(pr => pr.pull.body);
    const etag = etagOf(matches);
    if (matchesIfNoneMatch(request.headers.get('if-none-match'), etag)) return new Response(null, { status: 304, headers: { etag } });
    return json(200, matches, { etag });
  }

  function graphQLRead(body: Json): Response {
    const variables = body?.variables ?? {};
    const pr = find(String(variables.owner ?? ''), String(variables.repo ?? variables.name ?? ''), Number(variables.number));
    if (!pr) {
      return json(200, { data: { repository: null }, errors: [{ type: 'NOT_FOUND', path: ['repository'], message: 'Could not resolve to a Repository.' }] });
    }
    const response = structuredClone(pr.core.body);
    response.data.repository.pullRequest.id = pr.pull.body.node_id;
    return json(200, response);
  }

  function graphQLMutation(body: Json): Response {
    const field = /mutation[^{]*\{\s*(\w+)/.exec(body?.query ?? '')?.[1] ?? 'unknown';
    const id = String(body?.variables?.id ?? body?.variables?.input?.pullRequestId ?? '');
    const pr = byNodeId(id);
    if (!pr) return json(200, { data: { [field]: null }, errors: [{ type: 'NOT_FOUND', path: [field], message: `Could not resolve to a node with the global id of '${id}'` }] });
    if (field === 'markPullRequestReadyForReview') {
      pr.pull.body.draft = false;
      corePull(pr).isDraft = false;
      return json(200, { data: { [field]: { pullRequest: { isDraft: false } } } });
    }
    return json(200, { data: { [field]: { clientMutationId: null } } });
  }

  function merge(pr: PullRequest, body: Json): Response {
    const pull = pr.pull.body;
    const settings = pr.core.body.data.repository;
    const method = body?.merge_method ?? 'merge';
    const allowed: Record<string, boolean> = { merge: settings.mergeCommitAllowed, squash: settings.squashMergeAllowed, rebase: settings.rebaseMergeAllowed };
    if (pull.merged || pull.state !== 'open') return json(405, { message: 'Pull Request is not mergeable' });
    if (pull.draft) return json(405, { message: 'Pull Request is still a draft' });
    if (!allowed[method]) return json(405, { message: `${method} merges are not allowed on this repository.` });
    if (body?.sha && body.sha !== pull.head.sha) return json(409, { message: 'Head branch was modified. Review and try the merge again.' });
    const sha = createHash('sha1').update(`${pull.head.sha}:${method}`).digest('hex');
    Object.assign(pull, { merged: true, state: 'closed', merged_at: now(), closed_at: now(), merge_commit_sha: sha });
    Object.assign(corePull(pr), { merged: true, state: 'MERGED' });
    return json(200, { sha, merged: true, message: 'Pull Request successfully merged' });
  }

  function write(request: Request, segments: string[], body: Json): Response {
    if (segments[0] === 'graphql') return graphQLMutation(body);
    if (segments[0] !== 'repos' || segments.length < 6) return notFound();
    const pr = find(segments[1], segments[2], Number(segments[4]));
    if (!pr) return notFound();
    const route = `${request.method} ${segments[3]}/${segments.slice(5).join('/')}`;
    const viewer = { login: '[viewer]', id: 1, type: 'User' };
    if (route === 'PUT pulls/merge') return merge(pr, body);
    if (route === 'POST pulls/reviews') {
      const states: Record<string, string> = { APPROVE: 'APPROVED', REQUEST_CHANGES: 'CHANGES_REQUESTED', COMMENT: 'COMMENTED' };
      const id = nextId++;
      return json(200, { id, node_id: `PRR_${id}`, user: viewer, body: body?.body ?? '', state: states[body?.event] ?? 'PENDING', commit_id: body?.commit_id ?? pr.pull.body.head.sha, submitted_at: now(), author_association: 'MEMBER' });
    }
    if (route === 'POST issues/comments') {
      if (typeof body?.body !== 'string' || !body.body) return json(422, { message: 'Validation Failed', errors: [{ resource: 'IssueComment', code: 'missing_field', field: 'body' }] });
      const id = nextId++;
      const comment = { id, node_id: `IC_${id}`, user: viewer, body: body.body, created_at: now(), updated_at: now(), author_association: 'MEMBER', html_url: `https://github.com/${pr.owner}/${pr.repo}/pull/${pr.number}#issuecomment-${id}` };
      pr.comments.body.push(comment);
      return json(201, comment);
    }
    return notFound();
  }

  function control(request: Request, segments: string[], body: Json): Response {
    const action = `${request.method} ${segments[1] ?? ''}`;
    if (action === 'GET mutations') return json(200, mutations);
    if (action === 'GET misses') return json(200, misses);
    if (action === 'POST reset') {
      reset();
      return json(200, { reset: true });
    }
    if (action === 'POST advance') {
      try {
        return json(200, advanceHead(String(body?.pr ?? ''), body?.sha));
      } catch (error) {
        return json(404, { message: (error as Error).message });
      }
    }
    return notFound();
  }

  const server = Bun.serve({
    hostname: '127.0.0.1',
    port: options.port ?? 0,
    async fetch(request) {
      const url = new URL(request.url);
      const segments = url.pathname.split('/').filter(Boolean);
      const query = Object.fromEntries(url.searchParams);
      const text = request.method === 'GET' || request.method === 'HEAD' ? '' : await request.text();
      let body: Json = null;
      try {
        body = text ? JSON.parse(text) : null;
      } catch {
        body = text;
      }
      if (segments[0] === '_fixture') return control(request, segments, body);

      const isGraphQLRead = request.method === 'POST' && segments[0] === 'graphql' && !/^\s*mutation\b/.test(body?.query ?? '');
      if (isGraphQLRead) return graphQLRead(body);
      if (request.method === 'GET') {
        const response = read(request, segments, query, url.origin);
        if (response) return response;
        misses.push({ method: request.method, path: url.pathname, query });
        return notFound();
      }
      const response = write(request, segments, body);
      mutations.push({ seq: mutations.length + 1, method: request.method, path: url.pathname, query, body, status: response.status });
      return response;
    },
  });

  return {
    url: `http://127.0.0.1:${server.port}`,
    mutations,
    misses,
    advanceHead,
    reset,
    stop: () => server.stop(true),
  };
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { port: { type: 'string' } } });
  const server = await startFixtureServer({ port: values.port ? Number(values.port) : 0 });
  console.log(server.url);
  for (const signal of ['SIGINT', 'SIGTERM'] as const) process.on(signal, () => {
    server.stop();
    process.exit(0);
  });
}
