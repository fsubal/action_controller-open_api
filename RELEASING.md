# Releasing

The gem and the npm package have versions of their own. Pushing a tag tests the commit and publishes one of them:

| | Version | Tag | Workflow |
|---|---|---|---|
| Gem | `lib/action_controller/open_api/version.rb` | `gem-v0.1.0` | `release-gem.yml` |
| npm package | `packages/content-mapper/package.json` | `npm-v0.1.0` | `release-npm.yml` |

Both use trusted publishing, so the repository holds no API key or token. A published version can't be replaced, only yanked or deprecated.

## Choosing the version

The README says [what stays the same](README.md#versioning). For the gem:

| The release has | Raise |
|---|---|
| A change to something in the column "Stays the same", or a removal, or a check that becomes an error | Major |
| A feature, a new check (as a warning), a deprecation, **stricter** validation, an addition to the generated document, or a Ruby or Rails version dropped | Minor |
| Only fixes that make nothing fail that passed | Patch |

For the npm package, a breaking change raises the minor version until its 1.0.0. In either, mark a breaking change as **Breaking** in the changelog, and stricter validation as **Stricter**. If an app has to be changed for it, add the steps to `UPGRADING.md`.

## Each release

1. In a pull request, raise the version and give it a section with the day's date in `CHANGELOG.md`, or in `packages/content-mapper/CHANGELOG.md` for the npm package. There, also run:

   ```sh
   cd packages/content-mapper
   npm version <version> --no-git-tag-version
   npm install --package-lock-only --prefix example
   ```

2. Once it is merged, tag that commit of `main`:

   ```sh
   git fetch origin && git tag gem-v<version> origin/main && git push origin gem-v<version>
   ```

3. Approve the `release` environment on the workflow's page, if it asks for that.

The workflow stops before publishing if a test fails, or if the tag isn't the version or isn't on `main`.

## Once, before the first release

**GitHub:** create an environment named `release` (Settings → Environments) and add yourself as a required reviewer. Without one, a pushed tag publishes with no further question.

**RubyGems:** add a [pending trusted publisher](https://rubygems.org/profile/oidc/pending_trusted_publishers) with these values. It is valid for about 12 hours, so do it on the day.

| Field | Value |
|---|---|
| Gem name | `action_controller-open_api` |
| Repository owner | `fsubal` |
| Repository name | `action_controller-open_api`, without the owner |
| Workflow filename | `release-gem.yml` |
| Environment | `release` |

Then save your account's ID, the `id` at `https://rubygems.org/api/v1/profiles/<your handle>.json`, as the variable `RUBYGEMS_OWNER_ID` of the GitHub environment `release`. The first tag creates the gem in that account, and is refused without the ID.

**npm:** a trusted publisher is set in the settings of a package that exists, so publish the first version by hand:

```sh
cd packages/content-mapper
npm ci && npm login && npm publish
```

Push no `npm-v` tag for that version: its workflow would fail, as the version is taken. Before the second release, add a [trusted publisher](https://docs.npmjs.com/trusted-publishers) for GitHub Actions in the package's settings, with the same repository, workflow `release-npm.yml` and environment `release`, and allow `npm publish`. Do it shortly before that release: npm drops one that hasn't published within 2 days.
