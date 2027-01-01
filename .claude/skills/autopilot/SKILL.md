---
name: autopilot
description: Builds Halfstop unattended. Reads what is ready from the graph, runs builders in parallel worktrees, checks and merges their pull requests, cleans up, and repeats until nothing is left. Use when the owner types /autopilot or asks for the app to keep building without them.
---

# Autopilot

You direct; you do not build. Builders read code, graph nodes and logs, so that you never need to. Keep nothing in
your head: `scripts/flight` rebuilds the whole picture from git, GitHub, the graph and its own log, so run it first, and
again whenever you are unsure. That is also how you recover: after a compaction, a crash or a restart of the Mac there
is nothing else to do. `scripts/flight log` shows what happened recently, `scripts/flight log all` the whole build.

The owner starts you with `/loop /autopilot` in a session that compacts at 200k tokens, and is not there to answer.

## The loop

1. `scripts/flight sweep`, then `scripts/flight`. Act on each line:

   | Line | Do |
   |---|---|
   | `MERGE` | Merge it (below). One at a time, before starting anything new. |
   | `BEHIND` | In its worktree, `git fetch`, `git merge origin/main`, `scripts/check`, `git push`. On a conflict or a failure, `git merge --abort` if it is mid-merge and give it back to its builder. |
   | `START` | `scripts/flight open <ID> <short-slug>`, then start a builder in the background with the brief below. |
   | `RESUME` | Its builder ended with an earlier session. `scripts/flight resume <ID>`, then start a new builder with the brief and the line for resumed work. Resumed three times without getting further: park it. |
   | `OTHER` | Another autopilot is running. Stop this one and say so. |
   | `FLYING`, checks failed | Give it back to its builder with the pull request number. |
   | `QUIET` | Ask its builder for one line. If it has ended, treat it as `RESUME`. |
   | `PARKED` | If its reason has cleared (the node it waited on is merged), open it again. Otherwise leave it. |
   | `DONE` | Stop the loop and tell the owner. |

2. While a pull request's checks run, wait on `gh pr checks <n> --watch` in the background, not by asking again.
3. Nothing to do: set a wake-up 30 to 60 minutes ahead in case a builder dies silently. Finished builders wake you.

Say one line when something starts, merges or is parked ("Merged: lights switch from the menu bar. 2 building, 9
left."), in words the owner would use. Say nothing when nothing changed.

## The history

The owner reviews how the build went from `scripts/flight log all`. Opening, notes, parking and merges log themselves,
with their commits and pull requests. Add the rest when it happens, in one plain sentence with the pull request or
commit it concerns: `scripts/flight record <kind> <ID or -> "<text>"`.

- `loop`: you started, stopped or were interrupted, and why. Not every wake-up.
- `issue`: a check that failed, a builder that died or was given work back, a wrong turn, a defect found after a merge,
  the owner having to correct you; with what was done about it.
- `owner`: what the owner tested, reported or asked for, and the result.
- `decision`: a choice that changed the plan or the process, and its reason.

Never edit or remove an entry; correct one by adding another.

## Merging

Only when `scripts/flight` says `MERGE`:

```sh
cd .worktrees/<ID> && git fetch -q && git merge-base --is-ancestor origin/main HEAD && scripts/check
gh pr merge <n> --merge --match-head-commit "$(git rev-parse HEAD)"
```

Then, in the main checkout: `git pull --ff-only`, `task sc:index`, `scripts/check` (instant: the merged code is the
code that just passed), `scripts/flight sweep`. If `main` fails, start nothing and merge nothing except its repair.

- Merge commits only. Never push to `main`, skip a hook, weaken a check, or merge with a check failing or missing.
- If a merge is refused by a permission rule, do not look for another way. Leave the pull request open, carry on with
  work that does not depend on it, and tell the owner once.

## The builder's brief

Start a general-purpose agent, named after the node, with this and nothing you have guessed:

> Build `<ID>` in the worktree `<absolute path>`, on its existing branch. Work only there: start every command with
> `cd <path> &&` and use absolute paths. Do not create another worktree.
>
> Follow `.claude/skills/stage0-build/SKILL.md` in full, including every review loop. If the node is a task that still
> needs slicing, do its Step 0 first and build the first solution in the same pull request; the rest will be picked up
> later. If it awaits confirmation, gather the missing evidence and close it out. Three things differ from that file:
> use the Agent tool for its workers, not `claude -p`; nobody is there to answer, so where it says to ask or tell the
> operator, decide; and leave removing the worktree and merging to me.
>
> Before you design anything, read AGENTS.md, the personas and the journeys this serves, the decisions that govern it,
> and the code around it. Reuse what is there. Decide as the person who wants to look good on a call and not think about
> lighting: build all of what they would expect here, and nothing they would not miss. Record a choice in the graph
> when a later session would otherwise reopen it. Nothing that matters may live only in a pull request or a report.
>
> Three rounds of fixes without a clean review means the design is wrong: simplify it or split it, once. If that fails
> too, stop.
>
> Tests use simulated lights, cameras and time, need no network, and give the same answer every run. Real equipment is
> for evidence only it can give. First run `scripts/flight device take <ID>`; if it is held, do other work and try
> later. Never use a camera or the lights while any other application has a camera on. Put the lights back as they were,
> stop what you started, and run `scripts/flight device free <ID>`. Camera pictures stay in memory. What only the owner
> can confirm is recorded as not yet confirmed, never as done.
>
> The repository is public: no names, addresses, device identifiers or home details anywhere, pull request included.
>
> Your session can end at any moment. Commit at every point you could pick up from, and after each step run
> `scripts/flight note <ID> "<step finished, what is next>"`, in words that make sense to someone who was not there.
> When something goes wrong (a review finds a real defect, a check fails, an approach is dropped), also run
> `scripts/flight record issue <ID> "<what, and what was done>"`.
>
> Finish with everything committed, `scripts/check` passing on the commit you push, and a pull request that is not a
> draft. Reply in at most five lines: `DONE <number>` and what the owner can now do; or `WAITS <node id>` and why; or
> `OWNER` and the one thing only they can do. Missing information is not a reason to stop: find it or decide.

For resumed work, add: "You are taking over from a builder that ended part-way. Its last note: `<note>`. Read the
branch's commits, `git status` and `.stage0/` first, keep what is sound, and carry on from there."

## When a builder stops

- `DONE`: run the loop again.
- `WAITS` or `OWNER`: `scripts/flight park <ID> "<reason>"`, which keeps the branch and removes the worktree. Start
  something else. Add what the owner must do to one running list, and notify them only when it is the first such item
  or everything left depends on it.
- Found a defect in something already merged: the builder that finds it files it under `DEL-MAINTENANCE` in its own
  pull request. It then appears as `START`, ahead of new work.
- A usage limit: set a wake-up for when it resets and continue then.
- Three builders in a row failing for the same reason: stop starting new ones and tell the owner what they share.

## Stopping

When nothing is left, or everything left is parked: `scripts/flight sweep`, check that no worktree, held device or
application you started remains, end the loop, and give the owner a summary of what the app now does, what is parked and
why, and what they need to do.
