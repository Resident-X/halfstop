# Halfstop agent guide

Halfstop is a macOS menu bar utility for RGB video lights, first for Neewer TL97C tubes. Its main purpose is to make
the user look their best on video calls: the lights come on when a camera does, and keep adjusting to the face and
the room while the call runs. It also gives quick manual control: on/off, white, colour, effects.

**State:** lights are added and controlled by hand, come on when a camera is in use and go back after the call, and the
application can measure what each light does to the face; nothing adjusts by itself yet. The stack is native Swift
(DEC-NATIVE-SWIFT). What to do next comes from the graph (`staircase next RM-FIRST-RELEASE`, `/start-work`), not from
this file.

## The graph is the authority

What the system must do, why, and what is left to build live in `specs/`, managed with staircase.
Read it through the engine (`./engine/staircase show|trace|query|gaps|tree|next`, add `--format json`),
and change it through the engine (`/staircase-author`), never by hand-editing `.req.yaml`.

- Requirements are written to ISO/IEC/IEEE 29148: each is a "shall" statement that is necessary, singular,
  unambiguous, verifiable and feasible, and the set is complete and consistent.
- **Never write implementation as a requirement.** A requirement says what must be true for the user, not how the
  software does it. Test: does it still hold if the implementing technology is swapped? Mechanism goes in a decision
  node or the delivery chain. Thresholds and tuning constants are "the configured …"; their values live in config.
  - Implementation: "The app shall poll the system camera flag every two seconds."
  - Requirement: "When a selected camera comes into use, the application shall apply the call look within the
    configured time."
  - Words that usually mean a leak: a framework, protocol, product model, file, class, algorithm, screen control, or
    a bare number.
- Requirements hold for any user's desk. Which lights, cameras and preferences someone has is configuration. Devices
  are examples in rationale, never subjects of a requirement.
- Stop decomposing before a requirement is so specific that only one design could satisfy it.
- A decision node exists where a future session would otherwise reopen the question. A finding that matters later
  becomes a node. PR text and chat are not read again.
- When a question comes up, look in the graph first (`query`, `show`, `trace`): the user journeys and personas, then
  the governing decisions. If the graph is wrong, say so with the node and amend it deliberately. If it has no
  answer, settle the question and record it.
- Nothing is locked in until it is merged to `main`. On an unmerged branch, fix or remove nodes outright;
  deprecation and supersession are only for nodes `main` already holds.

## Delivery chain

The levels are roadmap (`RM-`), epic (`DEL-`) and task (`TSK-`); solutions (`SOL-`) are the buildable leaves, one PR
each. There is no milestone level: where upstream skills say "milestone", use whichever of epic or task fits.

- A level exists only where the work beneath it warrants one: no epic over a single task, no task that only wraps a
  single solution.
- Slice solutions large: the largest coherent change one build can implement and evidence in one PR.
- Work that delivers something a user would notice carries an end-to-end criterion closed by evidence, not only by
  its children finishing.
- **Vertical slices.** Each phase, and each task where it can, ends with something the user can run on their own Mac
  and lights. Layers with nothing to try are not a slice. The riskiest unknown is tested as early as it can be.
- **Gaps and upkeep go in `DEL-MAINTENANCE`**, a continuous lane outside the roadmap's phases: never sealed, one
  criterion for the lane, never one per item. Defects in delivered behaviour, clean-up and dependency updates attach
  there as a task or solution that names the requirement criterion it restores. A defect in the criterion being built
  is fixed in place. A finding is filed only if it affects a user journey or a requirement criterion; anything else
  is fixed when small, or dropped.

## Keep it small

- This is a quick, free GitHub project, not a product. People build it, install it with Homebrew, or download the
  release. No paid services or memberships.
- This is a small utility. Keep the graph in proportion to it; growth that outpaces the code is a finding, not a
  licence to keep going.
- Every slice is one PR that ships code or proof. Graph-only PRs are the exception.
- No restating the graph in prose docs. Docs here are for humans.

## Rules

- **Camera privacy.** Camera images are analysed on the user's machine, in memory. Halfstop never writes them to disk,
  logs them or sends them anywhere. The one exception is a picture given to an assistant that the user has connected,
  in a session in which the user has chosen to share pictures (`OBL-CAMERA-PRIVACY`). A tool that needs saved frames is
  explicit, opt-in and writes outside the repo.
- **Pure core.** Control and colour logic has no I/O and no direct clock access; readings and time are injected, so
  every control behaviour has a deterministic test that needs no light and no camera.
- **Minimal dependencies.** Platform frameworks and the standard library first.
- **Decide as the user.** When a choice is open, ask what someone who wants to look good on a call, and not think
  about lighting, would need. Record the choice at that level first, then derive the design.
- **Test what matters.** Test behaviour a user would notice breaking: what the lights are told to do, when, and the
  limits that protect eyes, calls and privacy. Use a simulated room, lights and camera. Do not write tests that
  restate the code or the platform. What only real equipment can show goes in a short hands-on check.
- **Proof.** Every claim of "works" needs a command that proves it. What only real hardware can prove is labelled
  as hardware-tested, with what was run and seen, and never implied by a simulated test.
- **Public-clean.** This repo is written to be public. No secrets, device addresses or identifiers, home details, or
  images of real people in code, fixtures, docs, commit messages or PR text. Test images are synthetic or openly
  licensed.
  `scripts/public-clean` checks every commit and its message; a private list outside the repo names what is real.
- **Third-party work.** Protocol facts may be learnt from other projects and are credited. Code is copied only when
  its licence allows it, with the licence kept.
- **Report in plain summaries.** Tell users what the system will do and why. Leave out node lists, criteria and
  inventories unless asked.

## Writing for users

The README and docs are for people who want good light on a call, not for developers. Less is more.

- The README stays under 450 words: what it is with one picture, download, what it works with, first use in up to five
  steps, what it does, privacy, limits, where to get help. Anything longer goes in `docs/HELP.md`, titled by symptom
  ("My light isn't found"). Add another page only when a real need outgrows these.
- Describe only what works in the release, and say what has not been tried on real equipment.
- Write to "you". One action per step. Use the exact words shown on screen. Split sentences over 25 words.
- No unexplained technical terms. Every claim names a number, a product or a limit.
- Avoid what makes text read as generated: sales words ("seamless", "powerful", "effortless", "crucial"), "not just X
  but Y", lists padded to three, sentences that trail off in an "-ing" comment, closing summaries, emoji, and a bold
  label on every bullet.
- State each fact once and link to it. A change a user can see updates the docs in the same pull request.
- Pictures show the real application with simulated lights. No real person appears without their agreement, and a
  staged or illustrated face says so in its caption.

## Workflow

```sh
task sc:init          # fresh clone: staircase binary, skills, embedder, index, git hooks
task sc:index         # after a pull
task sc:update        # newer staircase binary and skills
task check            # everything that must pass before a merge; instant if this exact code already passed
scripts/flight        # what is being built, what can start, and its worktrees in .worktrees/
```

The staircase engine and skills come from a private repo; without access to it, the code still builds and tests, and
`specs/` is readable as YAML.

Work reaches `main` only through pull requests (the pre-push hook refuses a direct push). Branch as
`req/<NODE-ID>/<slug>`; commit messages cite the criteria they advance: `feat(control): … [REQ-X.C1, .C2]`.
`/loop /autopilot` builds unattended.
PRs land as merge commits only: evidence cites branch commit SHAs, which must stay in `main`'s history.

Machine-specific context is in `CLAUDE.local.md`, which is git-ignored.
