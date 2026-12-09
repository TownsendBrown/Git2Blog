# Test Live Blog

A local Node.js reader for Git2Blog repositories. It opens the public [testblog-git2blog repository](https://github.com/TownsendBrown/testblog-git2blog) by default.

From the `Git2Blog` workspace, run these commands with Node.js 22 or later.

```sh
cd TestLiveBlog
npm ci
npm start
```

Open [the local blog](http://127.0.0.1:3000). The archive lists published posts newest first. Open a post to see its links and any attached Markdown paper.

To switch blogs, change `repositoryUrl` in [config.json](config.json) to another public GitHub repository URL, then restart the server with `npm start`. The repository must follow the Git2Blog format, with published posts in `main/*.json` and optional Markdown papers in `papers/`.

To test publishing, select the configured blog in Git2Blog and publish a post or an edit. Refresh the browser to read the latest content from the repository’s default branch. The viewer reads the public repository over the internet without signing in to GitHub.
