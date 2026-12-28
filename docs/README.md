# Technical guides

Centro de Control is a native macOS app (SwiftUI, Swift 6, macOS 15 or later) that finds the projects on your Mac, starts and stops them, and shows their logs. These guides describe how it works inside. For installation and daily use, start with the [project README](../README.md).

| Guide | Read it when you want to… |
| --- | --- |
| [Architecture](architecture.md) | Find your way around the source tree and follow the data from the scan to the notices. |
| [Project detection](project-detection.md) | Know why a project got a given badge, run option or Node version, and what the readiness gate checks. |
| [Recipes](recipes.md) | Teach the app a new stack with a JSON file, or look up the bundled recipes. |
| [Launcher contracts](launcher-contract.md) | Make a start script of your repo drive several services from the app. |
| [Diagnostics](diagnostics.md) | Run the app from a terminal without opening its window. |
| [Testing](testing.md) | Run the unit tests, the Node hook test and the detection corpus. |

The user interface is written in Spanish and translated to English. These guides quote the Spanish labels, with the meaning next to them when it is not obvious.

Paths such as `CentroDeControl/Discovery/ProjectScanner.swift` are relative to the repository root. "ERP" in type and file names is historical: it refers to the [full-stack launcher](launcher-contract.md#full-stack-launcher) integration.
