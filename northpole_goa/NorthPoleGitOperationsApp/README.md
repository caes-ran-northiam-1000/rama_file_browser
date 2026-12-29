# NorthPole Git Operations App

Standalone macOS Git workspace based on Rama File Browser's Git tools. The repository sidebar accepts one or multiple local Git folders by drag and drop, or through **Add Repositories**. Repositories are validated, remembered for the next launch, and can be removed from the sidebar without changing their files.

The detail view reuses the app's Git changes, staging, commit, branch, remote, history, diff, and GitHub workflows. Local changes and remote actions use the selected repository's existing Git configuration.

## Build

From this directory:

```sh
xcodegen generate
xcodebuild -project NorthPoleGitOperationsApp.xcodeproj -scheme NorthPoleGitOperationsApp -configuration Debug -destination 'platform=macOS' build
```
