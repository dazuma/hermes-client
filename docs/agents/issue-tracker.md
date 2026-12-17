# Issue tracker: Local markdown (default) + GitHub (promoted)

This repo uses two issue stores:

- **Local markdown (default).** New issues, specs, tickets, and wayfinder maps
  are written as files under `.scratch/`. `.scratch/` is gitignored: these are
  private working notes, never committed.
- **GitHub Issues (promoted / external).** Issues live on GitHub
  (`dazuma/hermes-client`) when they have been explicitly **promoted** from
  local, or when someone else filed them there. Use the `gh` CLI.

Unless the user says otherwise, "publish to the issue tracker" means **local**.

## Telling them apart

- A **path** (`.scratch/<feature>/issues/03-foo.md`) or a bare local number
  within a feature you're working on (`03`) is a local issue.
- A **`#N`** or a `github.com/.../issues/N` URL is a GitHub issue.
- When ambiguous, ask.

## Local conventions

- One feature per directory: `.scratch/<feature-slug>/`
- The spec is `.scratch/<feature-slug>/spec.md`
- Implementation issues are one file per ticket at
  `.scratch/<feature-slug>/issues/<NN>-<slug>.md`, numbered from `01`, never a
  single combined tickets file
- Triage state is a `Status:` line near the top of each issue file, using the
  label strings in `triage-labels.md`
- Comments and conversation history append to the bottom of the file under a
  `## Comments` heading
- Blocking is a `Blocked by: NN, NN` line near the top (a GitHub blocker is
  written `#N`)

## GitHub conventions

- **Create an issue**: `gh issue create --title "..." --body "..."`. Use a heredoc for multi-line bodies.
- **Read an issue**: `gh issue view <number> --json number,title,body,labels,comments`. Never use `--comments` (without a tty it drops the body).
- **List issues**: `gh issue list --state open --json number,title,body,labels,comments --jq '[.[] | {number, title, body, labels: [.labels[].name], comments: [.comments[].body]}]'` with appropriate `--label` and `--state` filters.
- **Make an issue a sub-issue of a parent**: `gh issue create --parent <parent> ...`, or `gh issue edit <parent> --add-sub-issue <child>` afterwards (`gh` 2.94+). Older `gh`: `gh api --method POST repos/<owner>/<repo>/issues/<parent>/sub_issues -F sub_issue_id=<child-db-id>` (database id, as in **Blocking** under Wayfinding). Without sub-issues, put `Part of #<parent>` at the top of the child body.
- **Comment on an issue**: `gh issue comment <number> --body "..."`
- **Apply / remove labels**: `gh issue edit <number> --add-label "..."` / `--remove-label "..."`
- **Close**: `gh issue close <number> --comment "..."`

Infer the repo from `git remote -v`; `gh` does this automatically when run inside a clone.

## Promoting a local issue to GitHub

Promote only when the user asks. The repo is **public**, so promotion publishes
the content. Show the user the title and body you'll post, and get an explicit
yes before creating the issue.

1. Create the GitHub issue: title from the file's heading, body from the file's
   content (keep the `## Comments` section; drop the `Status:` line). Rewrite
   local cross-references (`Blocked by: 03`, relative paths) into prose or `#N`
   references, because local paths mean nothing on GitHub.
2. Apply the triage label that matches the file's `Status:` line.
3. Update every other `.scratch/` file that references the promoted ticket
   (`Blocked by:`, map entries, links) to point at `#N` instead.
4. **Delete the local file.** GitHub is now the only source of truth for that
   issue.
5. Report the new issue's URL to the user.

If the promoted file is a feature's `spec.md` or a wayfinder `map.md`, ask the
user whether its child tickets should be promoted too before deleting anything.

## When a skill says "publish to the issue tracker"

Create a new file under `.scratch/<feature-slug>/` (creating the directory if
needed). Create a GitHub issue instead only if the user explicitly asks for it.

## When a skill says "fetch the relevant ticket"

For a local reference, read the file at the path. For `#N` or a GitHub URL, read
it as in **Read an issue** above. The user normally passes the path or number
directly.

## Triage

Triage covers both stores: local files whose `Status:` is `needs-triage` (or
which have no `Status:` line), and open GitHub issues labelled `needs-triage` or
carrying no triage label (issues filed by other people land there).

## Pull requests as a triage surface

**PRs as a request surface: no.** _(Set to `yes` if this repo treats external PRs as feature requests; `/triage` reads this flag.)_

When set to `yes`, PRs run through the same labels and states as GitHub issues, using the `gh pr` equivalents:

- **Read a PR**: `gh pr view <number> --json number,title,body,labels,comments` and `gh pr diff <number>` for the diff.
- **List external PRs for triage**: `gh api --paginate 'repos/{owner}/{repo}/pulls?state=open' --jq '.[] | select(.author_association | IN("OWNER","MEMBER","COLLABORATOR") | not) | {number, title, author: .user.login, author_association, labels: [.labels[].name]}'`.
- **Comment / label / close**: `gh pr comment`, `gh pr edit --add-label`/`--remove-label`, `gh pr close`.

GitHub shares one number space across issues and PRs, so a bare `#42` may be either: resolve with `gh pr view 42` and fall back to `gh issue view 42`.

## Wayfinding operations

Used by `/wayfinder`. Wayfinding is **local by default**. The **map** is a file
with one **child** file per ticket.

- **Map**: `.scratch/<effort>/map.md` (the Notes / Decisions-so-far / Fog body).
- **Child ticket**: `.scratch/<effort>/issues/NN-<slug>.md`, numbered from `01`, with the question in the body. A `Type:` line records the ticket type (`research`/`prototype`/`grilling`/`task`); a `Status:` line records `claimed`/`resolved`.
- **Implementation tickets** sliced by a map's task tickets live in the same `.scratch/<effort>/issues/` directory, numbered after the decision tickets, with `Status: ready-for-agent` and no `Type:` line. They are not wayfinder tickets: the frontier scan skips them, and the map links them from the slicing ticket's Decisions-so-far entry.
- **Blocking**: a `Blocked by: NN, NN` line near the top. A ticket is unblocked when every file it lists is `resolved` (and every `#N` it lists is closed).
- **Frontier**: scan `.scratch/<effort>/issues/` for files that are open, unblocked, and unclaimed; first by number wins.
- **Claim**: set `Status: claimed` and save before any work.
- **Resolve**: append the answer under an `## Answer` heading, set `Status: resolved`, then append a context pointer (gist + link) to the map's Decisions-so-far in `map.md`.

If the user asks to run a wayfinding effort on GitHub instead, use the GitHub
form: the map is an issue labelled `wayfinder:map`; children are sub-issues
labelled `wayfinder:<type>`; blocking uses GitHub's native issue dependencies
(`gh api --method POST repos/<owner>/<repo>/issues/<child>/dependencies/blocked_by -F issue_id=<blocker-db-id>`,
where the db id comes from `gh api repos/<owner>/<repo>/issues/<n> --jq .id`);
claim with `gh issue edit <n> --add-assignee @me`; resolve by commenting the
answer, closing, and appending a pointer to the map's Decisions-so-far.
