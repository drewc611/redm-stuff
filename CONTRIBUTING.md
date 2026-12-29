# Contributing

1. Branch from `main` and open a pull request. The rules for `main` are in `.github/rulesets/main.json`, which GitHub only applies once the owner imports it under Settings > Rules > Rulesets.
2. Run the tests listed in the [README](README.md#tests). A bug fix needs a test that fails without it.
3. Say what you ran on a live server and what you didn't.

Logic that doesn't need the game goes in its own file (`plan.lua`, `core.lua`, `cues.lua`), so it can be tested without it. Anything that writes to player data must be previewed, transactional and undoable.

## Releasing

1. Set the same version in all four `fxmanifest.lua` files and in `bots/package.json` and its lockfile, and move the changelog entries under it.
2. Merge, then `git tag v0.1.0 && git push origin v0.1.0`. The release workflow checks the versions and publishes the zip.
