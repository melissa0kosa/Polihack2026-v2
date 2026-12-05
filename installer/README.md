# Sparq Windows installer

`Sparq-Setup-<version>.exe` is built with [Inno Setup](https://jrsoftware.org/isinfo.php) by
`.github/workflows/release.yml` (issue #217).

## Make a release

1. Set the repository **variables** (Settings → Secrets and variables → Actions → Variables):
   `SUPABASE_URL`, `SUPABASE_ANON_KEY` (the public key) and `WORKER_URL` (the online worker, #218).
   These are public values compiled into the app; never put the service key or AI keys here.
2. Push a tag: `git tag v0.1.0 && git push origin v0.1.0` (or run the workflow by hand from the
   Actions tab). The workflow builds the app, packages it and attaches
   `Sparq-Setup-0.1.0.exe` to a GitHub Release.

## What the installer does

- Installs for the current user only (no administrator rights) in `%LOCALAPPDATA%\Programs\Sparq`.
- Start menu entry, optional desktop icon, uninstall from Windows Settings → Apps.
- Includes the Microsoft C++ runtime DLLs next to the app, so nothing else needs installing.
- It is not code-signed yet: the first time, Windows shows "Windows protected your PC". Click
  **More info → Run anyway**.

## Build it locally

```bash
cd app && flutter build windows --release --dart-define-from-file=<your settings json> && cd ..
bash installer/package.sh 0.1.0 "/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
```
