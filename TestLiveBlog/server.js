import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import MarkdownIt from "markdown-it";
import { createSnapshotLoader, getPaper, getPost, getPosts } from "./github.js";

const host = "127.0.0.1";
const port = Number(process.env.PORT ?? 3000);
const { repository, name, sourceUrl } = await loadRepository();
const siteName = name.replace(/-git2blog$/i, "") || name;
const getSnapshot = createSnapshotLoader(repository);
const markdown = new MarkdownIt({ html: false });
const styles = await readFile(new URL("./styles.css", import.meta.url));
const dateFormat = new Intl.DateTimeFormat("en-US", { dateStyle: "long", timeZone: "UTC" });
const entities = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" };

async function loadRepository() {
  let config;
  try {
    config = JSON.parse(await readFile(new URL("./config.json", import.meta.url), "utf8"));
  } catch (error) {
    throw new Error("Could not read config.json. Make sure it exists and contains valid JSON.", { cause: error });
  }

  const value = config?.repositoryUrl;
  const url = typeof value === "string" && URL.canParse(value) ? new URL(value) : null;
  const path = url && /^\/([a-z0-9-]+)\/([a-z0-9_.-]+)\/?$/i.exec(url.pathname);
  const name = path?.[2].replace(/\.git$/i, "");
  if (url?.origin !== "https://github.com" || url.username || url.password || !name || name === "." || name === "..") {
    throw new Error("Set repositoryUrl in config.json to a URL such as https://github.com/OWNER/REPOSITORY.");
  }

  const repository = `${path[1]}/${name}`;
  return { repository, name, sourceUrl: `https://github.com/${repository}` };
}

function escapeHtml(text) {
  return text.replace(/[&<>"']/g, (character) => entities[character]);
}

function publicationDate(date) {
  const timestamp = Date.parse(date);
  if (Number.isNaN(timestamp)) return `<p class="post-note">${escapeHtml(date)}</p>`;
  return `<time datetime="${escapeHtml(date)}">${dateFormat.format(timestamp)}</time>`;
}

function layout(title, content) {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${escapeHtml(title)}</title>
  <link rel="stylesheet" href="/styles.css">
</head>
<body>
  <header class="site-header">
    <div class="shell">
      <a class="site-name" href="/">${escapeHtml(siteName)}</a>
      <a class="source-link" href="${sourceUrl}">GitHub repository</a>
    </div>
  </header>
  <main class="shell">${content}</main>
</body>
</html>`;
}

function notice(title, message) {
  return `<section class="notice"><h1>${title}</h1><p>${message}</p></section>`;
}

function archive({ posts, skipped }) {
  const cards = posts.map((post) => `
    <article class="post-card">
      ${publicationDate(post.date)}
      <h2><a href="/posts/${encodeURIComponent(post.filename)}">${escapeHtml(post.title)}</a></h2>
      <p class="post-body">${escapeHtml(post.body)}</p>
    </article>`).join("");
  const empty = posts.length === 0 ? '<p class="notice">No published posts to display.</p>' : "";
  const errors = skipped ? `<p class="post-note">Skipped ${skipped} invalid post ${skipped === 1 ? "file" : "files"}.</p>` : "";
  return `<section class="intro"><h1>Published posts</h1></section>${errors}${empty}<div class="posts">${cards}</div>`;
}

function postLinks(links) {
  const items = links.flatMap((link) => {
    if (!URL.canParse(link)) return [];
    const url = new URL(link);
    if (url.protocol !== "https:" && url.protocol !== "http:") return [];
    return `<li><a href="${escapeHtml(url.href)}">${escapeHtml(link)}</a></li>`;
  }).join("");
  return items ? `<section class="post-links"><h2>Links</h2><ul>${items}</ul></section>` : "";
}

function article(post, paper) {
  const paperSection = paper === null
    ? '<p class="post-note">The linked paper could not be loaded.</p>'
    : `<div class="markdown">${markdown.render(paper ?? "")}</div>`;
  return `
    <a class="back-link" href="/">All posts</a>
    <article class="post-detail">
      ${publicationDate(post.date)}
      <h1>${escapeHtml(post.title)}</h1>
      <p class="post-body">${escapeHtml(post.body)}</p>
      ${postLinks(post.links)}
      ${post.paper ? `<section class="paper"><h2>Paper</h2>${paperSection}</section>` : ""}
    </article>`;
}

function postFilename(path) {
  const match = /^\/posts\/([^/]+)$/.exec(path);
  if (!match) return null;
  try {
    return decodeURIComponent(match[1]);
  } catch {
    return null;
  }
}

function sendPage(response, status, title, content) {
  response.writeHead(status, {
    "Content-Type": "text/html; charset=utf-8",
    "Cache-Control": "no-store",
    "Content-Security-Policy": "default-src 'none'; style-src 'self'; img-src https:; base-uri 'none'; frame-ancestors 'none'",
  });
  response.end(layout(title, content));
}

function notFound(response) {
  sendPage(response, 404, `Page not found | ${siteName}`, notice("Page not found", '<a href="/">Browse published posts</a>'));
}

const server = createServer(async (request, response) => {
  if (request.method !== "GET" && request.method !== "HEAD") {
    response.writeHead(405, { Allow: "GET, HEAD" }).end();
    return;
  }

  const path = request.url.split("?", 1)[0];
  if (path === "/styles.css") {
    response.writeHead(200, { "Content-Type": "text/css; charset=utf-8" }).end(styles);
    return;
  }

  const filename = postFilename(path);
  if (path !== "/" && !filename) return notFound(response);

  try {
    const snapshot = await getSnapshot();
    if (path === "/") {
      const posts = await getPosts(snapshot);
      sendPage(response, 200, siteName, archive(posts));
      return;
    }

    const post = await getPost(snapshot, filename);
    if (!post) return notFound(response);

    let paper;
    if (post.paper) {
      try {
        paper = await getPaper(snapshot, post.paper);
      } catch (error) {
        console.error(error);
        paper = null;
      }
    }
    sendPage(response, 200, `${post.title} | ${siteName}`, article(post, paper));
  } catch (error) {
    console.error(error);
    sendPage(response, 502, `GitHub unavailable | ${siteName}`, notice("Could not load the blog", "Check the connection to GitHub and refresh the page to retry."));
  }
});

server.listen(port, host, () => {
  console.log(`${siteName} is running at http://${host}:${server.address().port}`);
});
