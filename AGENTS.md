# Underway: notes for agents

What it is and how to use it: `README.md`. This file is about changing it. The repository is public, so nothing private goes
in it: no names of people's work, no keys, no addresses. (Micah's agents: the plan and the current state are in
`~/dotfiles/docs/underway/HANDOFF.md`.)

## How it fits together

    an agent's `underway` command  ->  one JSON file per task  ->  Underway on the Mac  ->  iCloud: the list, and answers back
    Little Herd's server (tasks)   ->  asked every 5 seconds   ->                       ->  Apple push: the Lock Screen card

- `Sources/UnderwayCore`: `Work` (a task), `Store` (its file), `Command` (the command line), `Herd` (Little Herd's answer turned into
  work, and joined with what agents report), `Conversations` (links into Claude and ChatGPT), `Phone` (what the card shows and
  when it is sent; pure, so test it here), `Cloud` (iCloud and encryption), `Health` (the phone's status screen).
- `Sources/UnderwayApp`: the island. `Board` decides what is open, `IslandView` draws it, `HerdLink` asks Little Herd, `PhoneLink`
  talks to iCloud and Apple.
- `ios/App` is the iPhone app, `ios/Card` the Lock Screen card, `ios/Shared` both. They compile some of the core files directly:
  a new core file they need goes in `ios/project.yml`.

## Rules

- **The Mac and the phone update separately.** New fields in `Work`, `Card`, `Desk` and `Handset` are optional, and each side
  must cope with an older other.
- **Tests:** `swift test --parallel`. Few, isolated, and seen to fail without the change. `UNDERWAY_HOME` points a trial at a scratch
  folder, so it never shows on the real island.
- **The simulator gets no pushes** and lets the card do things a real phone forbids. A change to the card isn't done until a
  real phone has shown it.
- **A card holds 4 KB**, and Apple allows its channel ten changes at once, then about one a minute. `PhoneCard` rations
  ordinary progress so that a question always goes straight away.
- **Quiet by design.** Only an agent's own question, problem or finish opens the island. The phone never makes a sound.
- Texts are for a person who doesn't write code. Before changing one, find everywhere it appears: island, list, card, README.

## Shipping

- `scripts/install` tests, builds and installs the Mac app. `scripts/testflight` tests, builds and uploads the iPhone app from a clean
  commit; the build number is the number of commits. Work is committed to `main`.
- An update of the phone app takes the card off until the app has been opened once.
