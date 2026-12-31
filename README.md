<img src="docs/icon.png" width="128" alt="">

# Underway

See what your agents are doing, and when they need you.

Underway puts a small island at the top of your Mac's screen, around the notch or on the menu bar. Any agent that can run a command, such as Claude Code or Codex, can show its progress there and ask you a question. An iPhone app shows the same work on your Lock Screen and in the Dynamic Island. It is being tested and isn't in the App Store yet.

<img src="docs/steps.png" width="444" alt="A piece of work called New checkout, on step 2 of 4, Test"> <img src="docs/ask.png" width="444" alt="A question with two choices, each saying what happens, one of them recommended">

- **Black and white while work goes on.** Amber means it needs you. Green means it's ready.
- **No made-up percentages.** The ring has one part for each step. The step under way glows, and work that goes quiet for ten minutes says so.
- **Questions you can decide on.** Why it matters, what each choice leads to, which one the agent recommends, and a picture if it helps.
- **Every agent, on every machine.** With [Little Herd](https://github.com/malpern/little-herd) watching from the same Mac, every Claude Code and Codex conversation it sees is here by itself, on this Mac or another. When an agent stops, its row says it's your turn, and an explicit question gets an amber **Awaiting answer** badge. Underway questions keep their choices. For a question reported by Little Herd, open the linked conversation to reply. An amber **Awaiting approval** label marks a permission request or a plan to review. Tap to open the conversation. This never grants permission. The compact Dynamic Island shows a shield and Review. Codex permission prompts require Little Herd’s optional session hooks. Archived chats, known helpers and stalled work stay off the island. The latest activity comes first.
- **One click to the conversation.** Click a task to open it in Claude or ChatGPT, or in Little Herd when it runs on another machine. On the iPhone, a tap on a task or the card opens it in the Claude or ChatGPT app. If a task has no conversation link, tapping its row explains why it can’t open. An Underway question opens the app, where you can answer it.
- **Thread permissions.** Swipe right on iPhone and tap Permissions. For a local Codex thread loaded by your Mac’s shared Codex server with a supported policy, choose Ask for approval, Approve for me or Full Access. Full Access requires confirmation. Underway checks the result with Codex. Changes apply to future turns and leave pending requests alone. For Claude Code, other Macs and unsupported Codex sessions, the sheet links to the conversation when a link is available.
- **Dismiss a thread.** Swipe left on iPhone or right-click a Mac row and choose Dismiss. A full swipe does it in one motion. Blocked alerts also have a ×. This clears Underway on both devices and the card. Work continues in the original conversation and stays visible in Little Herd. Progress and completion stay quiet. A fresh prompt, new blocker, question or permission request can bring the thread back. Questions and permissions cannot be dismissed.
- **Completed work.** Successes appear individually for two minutes, then collect under Completed until 24 hours after finishing. Tap the group on iPhone or click it on Mac to see the results. Swipe the group left or use its Mac menu to dismiss those results. Clear completed in iPhone options or the Mac context menu includes fresh successes too. Active work, questions, blockers and permission requests stay put, even in the same conversation. The Lock Screen returns to active work after two minutes.
- **Change your mind.** Tap Undo for six seconds, or use Recently Dismissed in the iPhone options or Mac context menu within 24 hours. Press ⌃⌥U to reach it when the island is empty. Restoring lets current work show again without restarting finished tasks. Blocked alerts still expire 24 hours after the report.
- **Compacting…** On the Mac running Underway, Codex can run `"$HOME/.local/bin/underway" compact-event` for both PreCompact and PostCompact. Review both hooks in Codex. They record a local marker during compaction without retaining the summary. The status replaces routine progress until the end event or a ten-minute timeout.
- **It stays out of the way.** It opens by itself only for a question, a problem or a finish, and disappears when there is no work.

## Install

You need macOS 27 and Xcode 27. There is no download yet.

```sh
git clone https://github.com/malpern/underway && cd underway && scripts/install
```

This tests and builds the app, puts it in Applications, and puts the `underway` command in `~/.local/bin`.

## Use it

Point at the island to open it, or press **⌃⌥U** from any app. Then **1**, **2** or **3** answers a question and **Esc** closes it. Without a notch, drag it along the menu bar to where you want it. Right-click for more.

## For agents

```sh
underway start  "New checkout" --steps "Build,Test,Review,Ship" --agent Claude
underway update "New checkout" "Running the full test suite" --step Test
underway ask    "New checkout" "Keep guest checkout?" \
                --why "One in five orders use it, but guests can't see their order history." \
                --option "Keep it: nothing changes for guests" \
                --option "Ask for an email: they can find their order later" \
                --recommend "Ask for an email"
underway done   "New checkout" "Live, and ready to try"
```

While work runs, the Mac, phone list, Lock Screen and Dynamic Island count down to the same estimated finish.
For a known forecast use `underway update "New checkout" --eta-seconds 300`
to show about five minutes left. Set it to zero to clear. The same option
works on `start`. Give the time left for the whole task, including later steps.

Underway can also estimate repeated tasks with the same title, agent and
steps. It uses the median of up to five recent successful runs on this Mac
when at least four agree within 25%. It keeps up to 256 timing samples
locally using hashed labels and ignores samples older than 30 days.
Handoff learns separately for each direction, operation and scope. Rehearsals
stay separate. Only successful operations count, using the same consistency
rule and a separate local history of up to 256 durations. The phone receives
only aggregate forecasts. Approval expiry and provider timeouts are separate.

Unknown or expired estimates show “Estimating…” or “…” in narrow spaces.
Quiet tasks and pending decisions hide the estimate. A countdown reaching
zero never marks the task done. Completion shows actual duration.

`ask` waits and prints the chosen answer. Run `underway help` for the rest. To have your agents use it, add this to your `CLAUDE.md` or `AGENTS.md`:

> Show work that takes more than a minute or two with `underway` (run `underway help` once). `update` lines may be technical. Write `ask`, `stuck` and `done` for a product owner: plain words about the product. Ask only what they alone can decide.

## How it works

Each piece of work is one small file in `~/Library/Application Support/Underway/work`. The command writes it and the app watches the folder. If Little Herd is watching from this Mac, Underway asks its server every five seconds what each agent is doing. That request never leaves the Mac. Work an agent reports and the conversation it came from are shown as one, because Claude Code and Codex tell the command which conversation runs it.

On its own, nothing leaves your Mac. If you use the iPhone app, your work is also kept in your own private iCloud, so your phone can read it. The card's updates are encrypted before they go through Apple's notification service. iCloud encrypts what it stores too, but only Advanced Data Protection keeps Apple from holding a key.

`swift test` runs the tests. MIT license.

### Paused tasks and local recovery

A supporting watcher can report a conversation stopped by a usage limit.
After two minutes, open **Paused** for the individual tasks. Dismiss a pause
or the group, undo within six seconds, or use Recently Dismissed. A reset
does not restart a task. A new prompt or active work brings it back.

For a registered project, use **Handoff** from the Mac menu or the phone’s
leading swipe or context menu. Preparing a checkpoint asks Little Herd to
save Git metadata on the Mac. The phone receives counts only. The checkpoint
is partial. Older coordinators cannot confirm a checkpoint.

With a recent Little Herd and Underway running on the Mac, **Handoff available**
appears for eligible personal desktop tasks at 5% subscription capacity or
less when the other verified subscription has more room. The check runs
about every two minutes. A waiting task close to reset may stay quiet.
Keep working or wait for reset to dismiss that offer. To turn off automatic
preparation, run `herd handoff automatic off` on the Mac.

On iPhone, tap **Handoff** or a low-capacity offer to review the entire
task privately over iCloud. No provider receives anything until you approve.
To chat without edits, use **More options (…) → Conversation only**.
Choose the excerpts, then **Start chat** and **Open conversation**.
Return via **Handoff conversations** in the menu. The Mac needs to be online
and retains the chat for seven days after the last reply. The original
desktop chat stays intact. If interrupted, check for a reply before retrying.

While a Handoff offer is available or a task transfer is running, the Mac
checks iCloud on its 15-second cycle even if a push notification is delayed.
The original 45-second request deadline still applies.

For eligible desktop conversations, choose the registered personal project if asked. Check both
accounts and the branch. Review the included filenames and exclude anything
sensitive. The last shareable request is selected. Open **Context** to adjust it. Stop the original agent and check for
unsaved changes, other writers and pending operations. Keep them stopped.
Tap **Hand off to Codex** or **Hand off to Claude** once. This confirms the original is stopped and grants edits immediately.

The destination can inspect included files and change source and tests,
including new files in included folders, without further approval. It works
for up to 12 steps, ten minutes and 64 changed files. Extra usage may apply.
It cannot run commands, tests or deployments. The original conversation
remains available. Before applying changes, the agent reviews the working copies against the
requests and can finish missed work. A successful transfer with a saved chat
closes the sheet. Find the result in **Handoff conversations**. The original task stays in its usual place.
Follow-ups cannot edit files. To skip saving a chat, open **Context**.
**Stop handoff** asks the Mac to stop at the next safe check. Wait for
confirmation. Already applied changes remain. Check the checkout after any
interruption and run tests before resuming.

For a single draft, choose **More options (…) → Draft or local recovery**.
**Review draft** separately
requests a private preview over iCloud. Verify the project and both personal
accounts. Choose a request and any other safe excerpts to share, then tap
**Request draft** for one tool-free response. You can include a small changed file
for a proposed replacement. Check every selection for sensitive content.
The receiving subscription may use extra usage. The draft stays separate.
To edit a file, turn on **Preview a changed file** before review. Choose
the registered personal project if asked, then select one request and the
file. When the provider proposes a replacement, open **Review edit** and
compare the current and proposed files. Stop the original agent, check for
running jobs and unsaved changes, then confirm on the phone. **Apply reviewed
edit** asks once more before replacing the file. Keep the original agent
stopped. It can resume independently. The Mac verifies the edit and saves
the original privately. Each additional edit needs a new review. Tests
and external operations do not run automatically.
If the task changes or consent expires, reopen Handoff for a new preview.

### Trying Handoff on iPhone

On a paired Mac with a matching Little Herd, start a one-day rehearsal with
Little Herd’s local `scripts/handoff-rehearsal start` command. Open **Handoffs
available** on the phone. Only the two **Demo** tasks have a simulated source
at 5%. Their sources are already stopped. Review the destination and request
before approving. Replies and edits use real subscription capacity and any
configured extra usage. When the title says **Paid extra usage**, Claude’s
percentage is the remaining paid allowance. Task handoff limits edits to the disposable
checkout. Enable the conversation option to keep talking after the edit.
Use `scripts/handoff-rehearsal stop` on the Mac to remove the demo rows.

### Automated Handoff checks

Run `scripts/check-handoff` on a development Mac with Little Herd rehearsal
support, Xcode, XcodeGen and build-slot. Use `scripts/check-handoff mac`
or `scripts/check-handoff phone` to run the two parts separately. Set
`HANDOFF_SIMULATOR` to select a different installed iPhone simulator.

The Mac tests pass synthetic letters through Underway and the installed
Little Herd coordinator code in fresh processes with disposable Git checkouts.
They verify the file contents, duplicate approval rejection and reopening
after restart. The simulator taps through consent, cancellation, the edit
receipt and a follow-up in each direction with in-memory replies.
Both suites substitute provider responses. Neither sends messages to real
agents, approves a live handoff or exercises physical-device iCloud delivery.

### Task timings

Right-click the Mac island and choose **Task Timings**, or open **Options → Status** on iPhone.
Both show seven-day medians and sample counts. Run `underway timings [days]` for up to 30 days.

- Run `underway visible "Pack fix"` once the first screenshot, preview, or runnable build is shared. An ask with a picture counts automatically. Ordinary updates and completion alone do not count.
- Waiting runs from an Underway question to its answer reaching the Mac. Work may continue during that time.
- Recovery measures a stuck task returning to work or finishing, and a usage or context pause followed by fresh activity in the same session. Resume with `update` on the same title. A new start resets the task.

Only intervals ending in the window count. The local history contains metric, end time and duration. The phone gets aggregates.

### See Result

Add each screenshot you want to share with a task. The command accepts PNG or JPEG and an optional caption.

```sh
underway result "Pack fix" --picture ./before.png --caption "Before"
underway result "Pack fix" --picture ./after.png --caption "After"
```

Choose **See Result** on the Mac or iPhone. The newest screenshot opens first. Use the thumbnails, arrow keys on Mac or a swipe on iPhone to compare. Double-click or double-tap to zoom. Results stay with completed work until it expires or is cleared. Starting the same title again starts an empty gallery.

The first screenshot counts toward the first visible result. Sharing one leaves questions, progress and the Lock Screen alone. Underway keeps an image copy and uses your private iCloud database for the phone. Check pictures and captions for private information before sharing.

### Task simulators

When Little Herd assigns a simulator, the active task shows the Mac, device
and runtime. The label follows reassignment and disappears on release. The
Mac reads the local assignment record and shares only the display label
with the phone. No test, notification or Lock Screen change is triggered.

### Screenshot feedback

In **See Result**, choose **Feedback** on a new screenshot reported by a linked agent. Tap a point or drag a box, then add text, a voice note of up to one minute, or both. You can skip the mark, play or remove audio, or cancel. Send queues immediately for the conversation shown. A queued message hasn't necessarily been read. A closed conversation may need reopening. Older screenshots without an originating machine remain viewable.

The iPhone uses the private encrypted mailbox. The Mac checks the task, screenshot and conversation and draws the mark on a copy. Install scripts/underway-feedback in ~/.local/bin on the Mac and each trusted agent host. The reporting command accepts UNDERWAY_ORIGIN set to mini (local default), air or linux (SSH aliases). Codex needs the queue command. For Claude Code, run underway-feedback install-hook with an existing settings file and start a new session. Feedback is picked up at the next tool result, stop or prompt. Voice notes include the recording and a best-effort local English transcript when Whisper is installed under ~/.pyenv/versions with the base model already cached. Feedback files live under ~/.local/state/underway-feedback on the agent host and remain there until removed.
