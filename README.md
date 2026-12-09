# Git2Blog

A mobile-first SwiftUI app for creating GitHub-backed blogs, keeping drafts on the device, and publishing JSON posts with optional Markdown papers. The three tabs are Blogs, Posts, and Settings. iPhone is the primary interface; iPad and Mac use the same models and controllers.

## Screenshots

### iPhone app

<p>
  <img src="Images/img3.png" width="190" alt="Blogs tab showing a GitHub-backed blog and its local draft count">
  <img src="Images/img1.png" width="190" alt="Posts tab listing local drafts and published posts">
  <img src="Images/img2.png" width="190" alt="Post editor with fields for a title, links, body, and optional Markdown paper">
  <img src="Images/img4.png" width="190" alt="Settings tab showing GitHub account and OAuth configuration">
</p>

### Local blog preview

The preview displays published posts from GitHub, including their links and Markdown papers. [Run the local preview](TestLiveBlog/README.md).

<p>
  <img src="Images/img5.png" width="380" alt="Local blog preview listing published posts">
  <img src="Images/img6.png" width="380" alt="Published post in the local blog preview with links and a rendered paper">
</p>

## Run in Xcode

1. Open `Git2Blog.xcodeproj` (the app project, not `Package.swift`).
2. Select the **Git2Blog** scheme and an **iPhone simulator**. My Mac is also supported.
3. Press **Command-R**. For a physical iPhone, choose your development team under the app target's **Signing & Capabilities** and select your device.

Requires Xcode with the installed project SDK. Deployment targets are macOS 14+, iOS 17+, and visionOS 1+. macOS and iOS simulator builds are verified; visionOS is not verified.

## Architecture and class approach

The app separates model operations, view presentation, and controller coordination, following the responsibilities discussed in the class MVC lectures. SwiftUI views replace storyboard views; action closures and field bindings carry UI events to the controllers. This is an adaptation of those responsibilities to SwiftUI, rather than a UIKit MVC implementation.

- `Core/`: Codable data models, draft validation, publication metadata, library updates, GitHub requests, and storage. These files do not import SwiftUI.
- `Controllers/AppController.swift`: connects the account and library controllers and coordinates navigation and account changes.
- `Controllers/SessionController.swift`: restores Keychain credentials, signs in, cancels sign-in, and refreshes tokens.
- `Controllers/LibraryController.swift`: coordinates blog discovery, account-scoped persistence, drafts, and publication.
- `Controllers/PostEditorController.swift`: autosaves editor changes, reports local errors, and handles publishing and deletion.
- `Views/`: renders controller state. Reusable rows and messages receive data and callbacks explicitly.

The existing async/await networking is retained. It goes beyond the callback syntax demonstrated in the lectures, but keeps requests in the model layer and UI updates on the main actor. Post downloads use a simple loop. Storage and networking protocols allow the controllers to be tested without Keychain access or GitHub credentials.

See [the architecture walkthrough](docs/Architecture.md) for a concrete event flow and the classroom resource references. The refactor was developed with AI assistance.

## Configure GitHub sign-in once

GitHub requires a registered OAuth application. You supply its public **Client ID**, never a client secret. The ID can be entered in the app; no source changes or server are necessary.

1. Open [GitHub → Settings → Developer settings → OAuth Apps → New OAuth App](https://github.com/settings/applications/new).
2. Use **Git2Blog Development** as the application name. For local testing, use `https://github.com` as the homepage and `http://127.0.0.1` as the authorization callback URL. This app uses device flow, so that callback is not visited and no local web server is needed.
3. Register the app and enable **Device Flow** in its settings.
4. Copy the **Client ID** into Git2Blog → **Settings → GitHub configuration**.
5. Tap **Sign In with GitHub**, copy the displayed code, and choose **Continue on GitHub**.
6. Enter the code and approve access. Return to Git2Blog; it detects approval automatically.

This version creates public repositories and requests the `public_repo` OAuth scope. GitHub's OAuth scope covers public repositories the account can manage, rather than being restricted to one selected blog. Tokens are kept in the device Keychain. The Client ID is a public application identifier and is stored in app preferences.

[GitHub device-flow documentation](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps#device-flow).

## Manual test checklist

1. **Create a blog.** In Blogs, create `xcode-test`. Confirm GitHub has a new `xcode-test-git2blog` repository, with `main/` and `papers/`. Empty directories contain `.gitkeep` placeholders because Git cannot store empty folders. No manifest or index is added.
2. **Discover blogs.** Refresh Blogs. Only repositories you own with the exact `-git2blog` suffix are listed. Create a second blog and verify both appear in the Posts dropdown.
3. **Keep a local draft.** Select a blog, tap New Post, and enter a title and body. Add optional URLs, one per line. Tap Done without publishing. Confirm the post is labeled Draft. Stop and rerun the app; the draft should still be there. There should be no JSON or Markdown upload for the draft.
4. **Publish a core post.** Open the draft and tap Publish without enabling a paper. Confirm it moves to Published and `main/<UTC timestamp>.json` appears on GitHub. Its only fields should be `date`, `title`, `links`, `body`, and `paper`. Missing links are `[]`; missing paper is `""`.
5. **Publish with a paper.** Create another post, enable Add a paper, and write Markdown. Publish and confirm the JSON and `papers/<UTC timestamp>.md` are added in the same Git commit. The JSON's `paper` value should match the relative Markdown path.
6. **Edit a published post.** Tap it in Posts. A local draft copy opens, including its paper. Change both and tap Done. Confirm GitHub is unchanged and both the published post and draft are listed. Publish the draft and verify the original files are updated, the original publication date is retained, and no duplicate post is added.
7. **Resume an edit.** Tap a published post that already has a local edit draft. The existing draft should resume with your changes intact.
8. **Recover from a failed upload.** Disconnect the Mac/device from the network and try to publish a draft. Confirm the error appears and the draft remains after restarting. Reconnect and retry. If GitHub accepted an earlier upload but its response was lost, retrying recognizes the matching files instead of adding another post.
9. **Verify conflict protection.** Create an edit draft, then change the original JSON or paper directly on GitHub. Publish the draft; it should report a conflict and preserve local content. To start over from the latest version, copy any edits you want to retain, delete the local draft, refresh posts, and edit the published post again.
10. **Account behavior.** Sign out and back in to the same account. Drafts should return. A different GitHub account must not see the first account's drafts. Blogs and published posts are cached so existing drafts remain usable when offline after sign-in has been restored.

Deleting a local draft does not delete anything on GitHub. Turning off a paper while editing clears the JSON link when published; it preserves the old Markdown file, which may be referenced elsewhere.

## Storage and format

Published content keeps the source blog's format:

```text
example-git2blog/
├── main/
│   └── <UTC timestamp>.json
└── papers/
    └── <UTC timestamp>.md
```

New filenames use UTC timestamps with millisecond precision. Existing paths are preserved when editing. JSON dates use UTC ISO 8601; the reader also accepts the date-only values in the original post template. `main/post_template.json` and placeholders are excluded from the post list. Invalid JSON posts are reported and skipped.

Local drafts, papers, blog discovery results, and published-post caches live in the app's Application Support directory in `Git2Blog/account-<GitHub user ID>.json`. Writes are atomic and accounts are separated by GitHub's numeric user ID. Signing out retains these files; deleting the app's data removes them. The app does not sync drafts between devices.

Publishing adds files to the current repository tree and advances its default branch without force. Changed source files cause a conflict. Branch protection can prevent publication; the local draft is retained. No website, hosting setup, or arbitrary repository import is included.

## Automated checks

The standalone Swift package tests the shared models and controllers without live GitHub credentials, Keychain access, or repository mutations:

```sh
swift test --scratch-path /tmp/Git2Blog-tests
```

Tests cover account-separated persistence, corrupt storage, the JSON format, suffix discovery with pagination, OAuth device polling, optional papers, paired publication, conflicting edits, branch-update failures, and retries after a lost response. Controller regressions cover offline restoration, autosaving, failed saves and deletions, stable retry paths, successful publication, storage failure after upload, sign-out failures, outdated refresh responses, and late editor updates after deletion or publication. Live GitHub authorization and writes require the manual test above.

On an iPhone, also check long post titles, large accessibility text, portrait and landscape layouts, swipe-to-delete, pull-to-refresh on an empty list, and the editor's Hide Keyboard action. Failed saves must keep the editor open. Loading an uncached blog should show a progress indicator before showing an empty state.
