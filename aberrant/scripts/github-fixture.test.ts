import { afterAll, beforeEach, expect, test } from 'bun:test';
import { startFixtureServer } from './github-fixture';

const server = await startFixtureServer();
afterAll(() => server.stop());
beforeEach(() => server.reset());

const pull = '/repos/ghostty-org/ghostty/pulls/15360';
const get = (path: string, headers: Record<string, string> = {}) => fetch(server.url + path, { headers });
const send = (method: string, path: string, body: unknown) =>
  fetch(server.url + path, { method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
const coreQuery = (number: number) =>
  send('POST', '/graphql', { query: 'query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){id headRefOid}}}', variables: { owner: 'ghostty-org', name: 'ghostty', number } });

test('serves the recorded pull, files, comments, diff and GraphQL core', async () => {
  const body = await (await get(pull)).json();
  expect(body.head.sha).toBe('ae3d11ad4fec6a1b984af26c26e682f24b784af2');
  expect((await (await get(`${pull}/files?per_page=100&page=1`)).json()).length).toBeGreaterThan(0);
  expect(Array.isArray(await (await get('/repos/ghostty-org/ghostty/issues/15360/comments')).json())).toBe(true);
  const diff = await get(pull, { accept: 'application/vnd.github.diff' });
  expect(diff.headers.get('content-type')).toContain('diff');
  expect(await diff.text()).toStartWith('diff --git');
  expect((await get('/repos/ghostty-org/ghostty/pulls/12726', { accept: 'application/vnd.github.diff' })).status).toBe(406);
  const core = await (await coreQuery(15360)).json();
  expect(core.data.repository.pullRequest.id).toBe(body.node_id);
  expect(core.data.repository.pullRequest.headRefOid).toBe(body.head.sha);
  expect(server.mutations).toHaveLength(0);
});

test('follows the 300-file pagination through rewritten link headers', async () => {
  let next: string | undefined = `${server.url}/repos/ghostty-org/ghostty/pulls/12726/files?per_page=100&page=1`;
  let files = 0;
  let pages = 0;
  while (next) {
    const response = await fetch(next);
    files += (await response.json()).length;
    pages++;
    next = /<([^>]+)>; rel="next"/.exec(response.headers.get('link') ?? '')?.[1];
    if (next) expect(next).toStartWith(server.url);
  }
  expect(pages).toBe(4);
  expect(files).toBeGreaterThan(300);
});

test('honors If-None-Match, and a moved head changes the ETag', async () => {
  const first = await get(pull);
  const etag = first.headers.get('etag')!;
  const cached = await get(pull, { 'if-none-match': etag });
  expect(cached.status).toBe(304);
  expect(await cached.text()).toBe('');
  expect((await get(pull, { 'if-none-match': etag.replace(/^W\//, '') })).status).toBe(304);
  expect((await get(pull, { 'if-none-match': 'W/"stale"' })).status).toBe(200);

  const moved = await (await send('POST', '/_fixture/advance', { pr: 'ghostty-org/ghostty#15360' })).json();
  expect(moved.before).toBe('ae3d11ad4fec6a1b984af26c26e682f24b784af2');
  expect(moved.after).toMatch(/^[0-9a-f]{40}$/);
  const after = await get(pull, { 'if-none-match': etag });
  expect(after.status).toBe(200);
  expect((await after.json()).head.sha).toBe(moved.after);
  expect((await (await coreQuery(15360)).json()).data.repository.pullRequest.headRefOid).toBe(moved.after);
  expect(server.advanceHead('open', 'f'.repeat(40)).after).toBe('f'.repeat(40));
});

test('records every mutation; merge with a stale SHA is refused, with the pinned SHA it squashes', async () => {
  const pinned = 'ae3d11ad4fec6a1b984af26c26e682f24b784af2';
  server.advanceHead('open');
  expect((await send('PUT', `${pull}/merge`, { sha: pinned, merge_method: 'squash' })).status).toBe(409);
  server.reset();
  const merged = await send('PUT', `${pull}/merge`, { sha: pinned, merge_method: 'squash' });
  expect(merged.status).toBe(200);
  expect((await merged.json()).merged).toBe(true);
  expect((await (await get(pull)).json()).merged).toBe(true);
  expect((await send('PUT', `${pull}/merge`, { sha: pinned, merge_method: 'squash' })).status).toBe(405);

  const comment = await send('POST', '/repos/ghostty-org/ghostty/issues/15360/comments', { body: 'hello' });
  expect(comment.status).toBe(201);
  const comments = await (await get('/repos/ghostty-org/ghostty/issues/15360/comments')).json();
  expect(comments.at(-1).body).toBe('hello');
  expect((await send('POST', `${pull}/reviews`, { event: 'APPROVE', commit_id: pinned })).status).toBe(200);

  const draftNode = (await (await get('/repos/ghostty-org/ghostty/pulls/15326')).json()).node_id;
  const ready = await send('POST', '/graphql', { query: 'mutation ReadyForReview($id: ID!) { markPullRequestReadyForReview(input: {pullRequestId: $id}) { pullRequest { isDraft } } }', variables: { id: draftNode } });
  expect((await ready.json()).data.markPullRequestReadyForReview.pullRequest.isDraft).toBe(false);

  const log = await (await get('/_fixture/mutations')).json();
  expect(log.map((m: { method: string; path: string; status: number }) => `${m.method} ${m.path} ${m.status}`)).toEqual([
    `PUT ${pull}/merge 200`,
    `PUT ${pull}/merge 405`,
    'POST /repos/ghostty-org/ghostty/issues/15360/comments 201',
    `POST ${pull}/reviews 200`,
    'POST /graphql 200',
  ]);
  expect(log[0].body).toEqual({ sha: pinned, merge_method: 'squash' });
});

test('lists pull requests by head branch and logs unmatched reads', async () => {
  const head = (await (await get(pull)).json()).head.ref;
  const listed = await (await get(`/repos/ghostty-org/ghostty/pulls?head=someone:${head}&state=all`)).json();
  expect(listed.map((p: { number: number }) => p.number)).toEqual([15360]);
  expect((await get('/repos/ghostty-org/ghostty/pulls/1')).status).toBe(404);
  expect(server.misses).toEqual([{ method: 'GET', path: '/repos/ghostty-org/ghostty/pulls/1', query: {} }]);
});
