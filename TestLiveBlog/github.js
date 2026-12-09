function github(repository, path, headers = {}) {
  return fetch(`https://api.github.com/repos/${repository}${path}`, {
    headers: { Accept: "application/vnd.github+json", ...headers },
    signal: AbortSignal.timeout(10_000),
  });
}

async function refreshSnapshot(repository, snapshot) {
  const headers = { "Cache-Control": "no-cache" };
  if (snapshot?.etag) headers["If-None-Match"] = snapshot.etag;

  // HEAD tracks the default branch. The tree pins every file to the same revision.
  const response = await github(repository, "/git/trees/HEAD?recursive=1", headers);
  if (response.status === 304 && snapshot) return snapshot;
  if (!response.ok) throw new Error(`GitHub tree request returned ${response.status}`);

  const { sha, tree, truncated } = await response.json();
  if (truncated) throw new Error("GitHub returned an incomplete repository tree");

  const etag = response.headers.get("etag");
  if (snapshot?.sha === sha) {
    snapshot.etag = etag;
    return snapshot;
  }

  const files = new Map(
    tree.filter(({ mode }) => mode === "100644" || mode === "100755")
      .map(({ path, sha }) => [path, sha]),
  );
  return { repository, sha, etag, files, blobs: new Map() };
}

export function createSnapshotLoader(repository) {
  let snapshot;
  let pendingRefresh;

  return function getSnapshot() {
    pendingRefresh ??= refreshSnapshot(repository, snapshot)
      .then((updated) => {
        snapshot = updated;
        return snapshot;
      })
      .finally(() => { pendingRefresh = undefined; });
    return pendingRefresh;
  };
}

async function fetchBlob(repository, sha) {
  const response = await github(repository, `/git/blobs/${sha}`, { Accept: "application/vnd.github.raw+json" });
  if (!response.ok) throw new Error(`GitHub file request returned ${response.status}`);
  return response.text();
}

function readFile({ repository, files, blobs }, path) {
  const sha = files.get(path);
  if (!sha) return null;

  if (!blobs.has(sha)) {
    blobs.set(sha, fetchBlob(repository, sha).catch((error) => {
      blobs.delete(sha);
      throw error;
    }));
  }
  return blobs.get(sha);
}

function isPostPath(path) {
  return /^main\/[^/]+\.json$/.test(path) && path !== "main/post_template.json";
}

function parsePost(text) {
  try {
    const post = JSON.parse(text);
    if ([post.date, post.title, post.body, post.paper].every((value) => typeof value === "string")
      && Array.isArray(post.links) && post.links.every((link) => typeof link === "string")) {
      return post;
    }
  } catch {
    // A malformed file should not prevent readers from opening the other posts.
  }
  return null;
}

export async function getPosts(snapshot) {
  const paths = [...snapshot.files.keys()].filter(isPostPath);
  const entries = await Promise.all(paths.map(async (path) => {
    const text = await readFile(snapshot, path);
    const post = parsePost(text);
    return post && { ...post, filename: path.slice("main/".length) };
  }));
  const posts = entries.filter(Boolean).sort((a, b) => {
    const first = Date.parse(a.date);
    const second = Date.parse(b.date);
    const firstTime = Number.isNaN(first) ? -Infinity : first;
    const secondTime = Number.isNaN(second) ? -Infinity : second;
    return secondTime - firstTime || b.filename.localeCompare(a.filename);
  });
  return { posts, skipped: entries.length - posts.length };
}

export async function getPost(snapshot, filename) {
  const path = `main/${filename}`;
  if (!isPostPath(path)) return null;
  const text = await readFile(snapshot, path);
  return text === null ? null : parsePost(text);
}

export function getPaper(snapshot, path) {
  if (!/^papers\/.+\.md$/.test(path) || path.split("/").some((part) => ["", ".", ".."].includes(part))) {
    return null;
  }
  return readFile(snapshot, path);
}
