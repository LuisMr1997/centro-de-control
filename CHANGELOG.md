# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.0.0] - 2026-12-28

First public release. Download it from [GitHub Releases](https://github.com/LuisMr1997/centro-de-control/releases/tag/v1.0.0).

### Added

- Environments sidebar with search, pinned projects, live state and a configurable environments home.
- Detection of web, Expo, React Native, Android, Docker Compose, script and launcher projects, plus a catalog of 34 JSON recipes that users can extend.
- Start, stop and restart with live process state, ports, exit causes and a readiness gate before launching.
- Setup sheet that installs missing runtimes, tools and dependencies, creates `.env` files and starts the project.
- Log viewer with normalized colors, vertical JSON, folded framework frames, filters and clickable links.
- In-app notices for errors that block a project.
- Panels for repository launchers and Docker Compose, and support for running Mule 3 projects.
- Integration with terminals, editors and 17 coding agent command-line tools, including shell alias profiles.
- Coding agent usage limits through the CodexBar CLI.
- Destinations that show, switch, build for and verify where a project points, with credentials in the Keychain.
- Inspection of Java, Android and web build artifacts.
- Scheduled task lists for Spring, NestJS and launchers that provide them.
- Outgoing HTTP call viewer for Node web projects, Android apps that log through OkHttp, and launchers that provide records.
- Android device and emulator support, including a free emulator choice when the selected one is busy.
- Command palette, menu bar extra, RAM and CPU per environment, and a stop picker.
- Command-line diagnostics.
- Spanish and English interface.
- Public documentation, contribution guides and MIT license.
- One-time migration of the data stored by builds named ERPControl: settings, logs, device backups, caches and destination credentials. Projects those builds started are still recognized as running.

### Changed

- The project is now named CentroDeControl everywhere: Xcode project, targets, scheme and source folders.
- The bundle identifier is now `com.luismarin.CentroDeControl`, so macOS asks again for access to protected folders and can ask for access to the saved credentials.
- The app's logs, caches and device backups are now stored in folders named after CentroDeControl.
- The Node hook reads its log path from `CENTRODECONTROL_OUTBOUND_LOG`. `ERPCONTROL_OUTBOUND_LOG` still works.
