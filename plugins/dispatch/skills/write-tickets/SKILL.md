---
name: write-tickets
description: Use when turning a feature idea, PRD, bug list, or roadmap into dispatch tickets, or when refining a rough ticket until a worker can build it without asking questions.
argument-hint: <what to build or a path to a PRD> | backlog <roadmap or path> | <ticket id to refine>
---

# Write Tickets

Workers can't ask questions, so a ticket has to answer them in advance. Every finished ticket must pass this test: someone who has never spoken to the user could build it and prove it's done.

Request: $ARGUMENTS

## Pick the mode

- **Backlog**, when the request starts with `backlog`: sketch a roadmap as rough tickets, without settling their details yet.
- **Refine**, when the request names existing tickets, such as `#17` or `17 18`: turn rough tickets into finished ones.
- **Write**, for anything else: go from an idea or PRD straight to finished tickets.

Rough and finished tickets both carry `dispatch-draft`. A rough ticket has no Eval, and the router won't build a ticket without one, so a rough ticket can't be built by mistake.

## Write

1. Read `${CLAUDE_PLUGIN_ROOT}/skills/tracker/SKILL.md` and load the adapters it names.
2. Read the request and the code it affects, so you ask only what the code can't answer.
3. Split the work into tickets. Each one is a single reviewable PR that is useful on its own.
4. Ask the user about every open decision, one question at a time, until none remain. Offer concrete options and your recommendation.
5. Show the user the ticket titles and what each waits on, and adjust until they agree.
6. Run `create` for each ticket, in dependency order, then `add-blocker` for each dependency.
7. List the tickets with links, then offer to mark tickets ready, as below.

## Backlog

The aim is a list the user can see, order, and pick from. Settle no details yet: ask only what you need to split the work sensibly.

1. Read the tracker skill and adapters, as in Write.
2. Read the roadmap and skim the code, so each ticket names the area it touches. Run `list dispatch-draft` and `list dispatch-ready`, and leave out anything an open ticket already covers.
3. Split the roadmap into tickets of one reviewable PR each. Where an item is too vague to split, make it one rough ticket and say so in its Open questions.
4. Show the user the titles, grouped the way the roadmap groups them, with what each waits on. Adjust until they agree.
5. Run `create-rough` for each, in dependency order, then `add-blocker` for each dependency.
6. List the tickets with links, and tell the user to refine the ones they want built next with `/dispatch:write-tickets <id>`.
7. Offer to mark tickets ready, as below. The tickets you just made are rough, so offer only finished ones that were already there.

## Refine

1. Read the tracker skill and adapters, as in Write, then run `show <id>` for each ticket named.
2. Read the code the ticket affects.
3. Ask about every open question the ticket lists, and every other open decision, as in Write step 4.
4. If the work turns out to be more than one PR, split it: the named ticket becomes the first, and `create` makes the rest. Agree the split with the user first.
5. Write the finished ticket in the ticket format, keeping its title unless the user agrees a better one, and save it with `edit-body`. Move anything the rough ticket said that still matters into the right section.
6. List what you refined with links, then offer to mark tickets ready, as below.

## Offer to mark tickets ready

`dispatch-ready` is what lets the router build a ticket, so it's the user's call. Ask them, and never set it without their answer.

1. Run `list dispatch-draft`, then `show <id>` for each ticket you didn't write or refine this time. Keep the finished ones, meaning those with an Eval. The tickets you just wrote or refined are finished already.
2. If there are none, tell the user their tickets stay in `dispatch-draft` until they're refined, and stop.
3. Otherwise list the finished tickets, those from this session first, each with its link and any open blockers. A blocked ticket can still be marked ready: the router holds it until its blockers close.
4. Ask which ones to move to `dispatch-ready`. Let them answer all, some, or none, and don't pick for them.
5. Run `set-status <id> dispatch-draft dispatch-ready` for each ticket they name, and only those. Tell them which moved and which stayed in `dispatch-draft`, and that the router builds ready tickets the next time it looks.

## What each section holds

| Section | Contents |
|---|---|
| Goal | What changes for the user, in a sentence or two |
| Requirements | Every behavior, specific enough to check |
| Touches | Files, modules, or areas expected to change |
| Must not touch | Areas the worker has to leave alone |
| Decisions | Each choice the user made, and why |
| How to run | Commands to start and test this change |
| Checks | One observable check per requirement |
| Edge cases | What could go wrong, and the expected behavior |
| Done means | The final state, in a sentence |

A rough ticket holds only a Goal, the areas it Touches as far as you can tell, its Open questions, and where in the roadmap it came from.

## Writing checks

A check states an action and a result that anyone can verify.

```markdown
- [ ] `curl -s localhost:3000/health` returns status 200 with body `{"ok":true}`
- [ ] Submitting the form with an empty email shows "Email is required" and sends no request
```

If you can't write the check, the requirement isn't clear yet. Go back and ask.

### Checks that need the running app or a browser

When the repo's `.claude/dispatch.json` sets `isolation`, a tester can start the app on the worktree's own port and data, and drive a headless browser. These checks belong in the Eval like any other:

- Give paths, not addresses: "sign in at `/dev/sign-in` as Priya", not "at `https://localhost:7192/dev/sign-in`". The tester's app runs on a port of its own.
- Name the worktree's own data the same way: a database the check queries is the one `isolation.env` names, not the person's.
- Say who does what, what they click, and what should show, so the tester can follow the steps without guessing.
- Start the app in How to run with `isolate.sh start`, not the repo's usual run command.

Without `isolation`, the tester won't start the app, so a check that needs it can't pass. Suggest setting `isolation` up with `/dispatch:init`. Otherwise, put those checks under a `## Before merging` heading after the Eval, for the person who merges.
