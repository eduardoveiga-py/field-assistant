# Impact Assessment — Preview PWA on GitHub Pages & Branded Beta IPA Channel (`beta-test`)

- **Task ID:** `FA-CI-BETA-PAGES-AND-IPA-CHANNEL`
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Date:** 2026-12-07

## 1. Problem & Desired Outcome
During feature-branch testing prior to merging into `master` or tagging an official release (`v*`):
1. Test runs in `ci.yml` previously built `web-release` and `ios-release` only as workflow artifacts (which require GitHub authentication, wrap the `.ipa` inside `.zip`, and do not deploy the PWA or serve an AltStore/SideStore/LiveContainer catalog URL).
2. The owner requested that **every test run** (non-release `workflow_dispatch` on working branches):
   - Publish the tested PWA to GitHub Pages (`https://eduardoveiga-py.github.io/field-assistant/`) automatically (`deploy_pages_preview` default `true`);
   - Publish an alternate unsigned Beta IPA (`app-beta-unsigned.ipa`) + Beta manifest (`apps-beta.json`) on a dedicated non-latest GitHub Pre-release (`beta-test`), clearly branded with a distinct **Beta app icon** (Amber/Orange map icon + `"BETA"` badge) and display name (`Ministério BETA`).

## 2. Safeguards & Production Isolation
- **Official Release Untouched:** `apps.json`, `ios/Runner/Assets.xcassets/AppIcon.appiconset/*`, `web/icons/*`, `web/manifest.json`, and `v*` tag releases remain 100% unchanged on Git/master. Beta icon/manifest patching happens **strictly in CI runner temporary workspace** only when `github.event_name == 'workflow_dispatch' && github.ref != 'refs/heads/master' && !startsWith(github.ref, 'refs/tags/v')`.
- **PR Isolation:** External/Dependabot `pull_request` events NEVER trigger `deploy_web_pages`, Beta icon swaps, or `publish_beta_prerelease`.
- **GitHub Pages Environment Policy:** Added `feat/*` and `fix/*` alongside `master` and `v*` on `github-pages` environment (`custom_branch_policies: true`). Since GitHub Pages hosts one site per repository, branch preview runs temporarily update `https://eduardoveiga-py.github.io/field-assistant/`, and running `ci.yml` on `master` (or merging the PR) restores stable production Web.
- **No Recursive Tag Loops:** Pre-release uses tag `beta-test` (does not match `tags: ['v*']` or `release-please`).
- **Playwright E2E Compatibility:** Beta `web/manifest.json` (`Ministério Pessoal BETA`) and `web/index.html` (`<title>Ministério Pessoal BETA</title>`) retain the substring `Ministério Pessoal` so `tool/web_e2e_test.mjs` continues validating real headless Chromium boot, WASM SQLite, and CSP cleanly.

## 3. Affected Files
- `tool/generate_beta_icons.ps1` (new generator script)
- `tool/beta_icons/ios/*.png` and `tool/beta_icons/web/*.png` (checked-in Beta icon assets)
- `.github/workflows/ci.yml`
- `AGENTS.md`, `.agents/rules/field-assistant-ci-gate.md`, `.agents/skills/github-pr-guardian/SKILL.md`
- `docs/engineering/impact-assessments/FA-CI-BETA-PAGES-AND-IPA-CHANNEL.md`

## 4. Verification Plan
- Visually inspect generated `1024x1024` and `120x120` Beta PNG icons via `read_file`.
- Validate YAML syntax of all `.github/**/*.yml` files locally and inspect script injection hygiene (env-var binding for all `github.*` strings).
- Run `.\tool\pre_push.ps1` (`dart format` + `flutter analyze`), commit, push, trigger `gh workflow run ci.yml --ref feat/second-brain-ux-and-bugfixes`, and confirm end-to-end completion of `deploy_web_pages` and `publish_beta_prerelease`!
