# VS Code in a project that uses the content mapper

## Set up

1. The extension: `code --install-extension TypeScriptTeam.native-preview`
2. In the folder **people open in VS Code**:

   ```jsonc
   // .vscode/settings.json
   {
     "js/ts.experimental.useTsgo": true,
     "js/ts.tsdk.path": "./node_modules/typescript"
   }
   ```

   ```jsonc
   // .vscode/extensions.json, so that VS Code offers the extension to everyone
   { "recommendations": ["TypeScriptTeam.native-preview"] }
   ```

3. Reload the window, trust the workspace, open a `.ts` file, and accept the prompt to use the workspace's TypeScript.
4. Hover over a schema import. It should show the operation's `parameters` and `responses`, and `route` if the routes file has it.

Commit both files, and tell the team before they land: **`useTsgo` turns off the built-in TypeScript support, so anyone without the extension loses completion and errors altogether**, silently.

## `js/ts.tsdk.path`

Relative to the opened folder, not to `.vscode/`. Settings in a subfolder's `.vscode/` are ignored unless that folder is the one opened.

| Opened | Settings file | Path |
|---|---|---|
| Rails root, with `package.json` there | `.vscode/settings.json` | `./node_modules/typescript` |
| Repository root, frontend in `web/` | `.vscode/settings.json` | `./web/node_modules/typescript` |
| `web/` itself | `web/.vscode/settings.json` | `./node_modules/typescript` |
| A multi-root `.code-workspace` | `"settings"` in the `.code-workspace` file | Relative to that file's directory |

If people open both the root and `web/`, commit both files.

- Name the `typescript` package itself. `node_modules/typescript/lib` was right for older versions, and `@typescript/typescript-darwin-arm64` holds only one platform's binary and isn't recognized.
- With TypeScript 6 and 7 side by side, use the alias: `./node_modules/typescript-7`.
- **A wrong path gives no error.** The extension uses the TypeScript it comes with. Run "TypeScript: Select TypeScript Version", or see the "TypeScript 7" output channel, for the one in use.

Content mappers are on by default (`js/ts.contentMappers.enabled`), in trusted workspaces only. The editor has no `--runExternalCode` to set.

## When types don't appear

Run `tsc --noEmit --runExternalCode` first. If that fails too, the editor isn't the problem; see the table in SKILL.md. If it passes:

| What you see | Do this |
|---|---|
| No TypeScript features at all | Install the extension, or trust the workspace: it doesn't run in Restricted Mode |
| Nothing until some `.ts` file is opened | Expected: a YAML file doesn't start the extension |
| `Cannot find module '….schema.yaml'` | The file belongs to no tsconfig with `contentMappers`. Check `include`, and that the nearest tsconfig is the one you mean |
| `… is not a module` or `has no default export`, with a valid schema | The mapper didn't run. It is started as `node`, which an app opened from the Dock may not have on its `PATH` if mise, nvm or asdf sets it. Quit VS Code and start it with `code .` from a terminal where `node -v` works |
| `has no default export`, with an error in the schema file | Fix the schema |
| Errors remain after `npm install` or a tsconfig change | "Developer: Reload Window" |

- **In a dev container or over SSH**, the extension and Node must be on the remote side: list the extension in `devcontainer.json` under `customizations.vscode.extensions`.
- Red Hat's YAML extension reports its own errors on schema files. Those marked `yaml` aren't from the mapper.
- Go to definition doesn't lead into a schema file.
- ESLint in the editor uses the old TypeScript; see "TypeScript 7 beside older tools" in SKILL.md.
