# Security policy

## Supported versions

Version 1.0 has not been released yet. Security fixes are made on the default branch only.

## Report a vulnerability

**Do not open a public issue.** Report it privately through GitHub Security Advisories:

1. Open the repository's **Security** tab.
2. Choose **Report a vulnerability**, or go to the [new advisory form](../../security/advisories/new).

If the form is not available, contact the maintainer through GitHub and ask for a private channel, without including any details.

Please include:

- the commit you tested and your macOS version;
- the steps to reproduce the problem, with a minimal example repository or recipe if possible;
- what an attacker could achieve;
- any fix or workaround you know of.

Remove credentials, private hosts and personal data from logs and screenshots.

Reports are handled on a best-effort basis. Please keep the problem private until a fix is available or a disclosure date has been agreed.

## Security model

Centro de Control is a local development tool. Knowing its limits will help you use it safely.

### It is not sandboxed

App Sandbox and the hardened runtime are disabled. The app, and everything it starts, has the same access to your files, network and processes as your macOS user. macOS privacy prompts still apply.

### It runs local commands

- Values the app reads from a repository, such as runtime versions, package manager names, application ids and folder names, are quoted before they reach a shell, so they are treated as text. This does not make the project's own code safe to run.
- Starting or preparing a project runs its scripts, build tools and package managers, which can execute code from the repository and its dependencies.
- **Scanning can execute code.** To read a launcher's service list, the app runs `bash <script> json` for a detected `run*.sh` or `start*.sh` script that declares a `json` branch, without asking. A `docs_lm/levantar-local.sh` launcher found by the scan is also called this way, repeatedly.
- **Opening the setup sheet can execute code.** The sheet opens by itself for a repository that appears in an environment folder. To find out what is missing, it can run the check of a bundled recipe, and some checks evaluate files of the repository: `bundle check`, for example, runs the Ruby code in the `Gemfile`.
- **Do not place repositories you do not trust inside an environment folder.**
- Recipes you add yourself must be reviewed before the app runs any of their commands, `installedCheck` included, and again whenever they change. The `--setup-run` and `--selftest` flags refuse a recipe that has not been reviewed. Bundled recipes are trusted.
- Agent and tool detection starts your login shell, which runs your shell configuration files.

### Downloads

Setup installs tools only after you start it. mise is installed by piping its official installer from `https://mise.run` to a shell. The CodexBar CLI is checked against the SHA-256 published with its GitHub release, and Mule runtimes against the SHA-1 published by their repository. These checks detect damaged downloads, but they do not protect you if the publisher itself is compromised.

If a Node version or its yarn or pnpm is missing when a project starts, the launch command can also install it.

### Secrets

- Destination database user names and passwords are stored in the macOS Keychain. Other destination values are stored as plain JSON in Application Support.
- Older builds saved those credentials under the Keychain service `com.luismarin.ERPControl.destinos`. The first launch of a newer build copies them to `com.luismarin.CentroDeControl.destinos`, and macOS can ask you to allow access to each one. The old items are not deleted: once the new build shows your credentials, you can remove them in Keychain Access.
- When you apply a destination, its credentials can be written into the project's own configuration files, because the project reads them there.
- Values entered for a `.env` file are stored in that file as plain text.

### Logs and backups

- Process output is stored in `~/Library/Logs/CentroDeControl` as plain text.
- Node web projects started from the app load a hook that records outgoing HTTP calls, including headers and bodies. It masks common secret names, but it cannot recognize every secret. Calls read from Android logs contain whatever the app itself logged.
- Replacing an Android app signed with another key can save its data as an unencrypted backup in Application Support.

Review these files before you share them.

## In scope

Examples of problems worth reporting:

- command injection through a project name, path, branch, configuration value or device name;
- a recipe that runs without the required review;
- code that runs in a situation not described above;
- credentials exposed in the interface, logs or files where they should be masked or kept in the Keychain;
- a download accepted despite a failed checksum.

A project running its own code after you start it is expected behavior. Report vulnerabilities in third-party tools to their maintainers.
