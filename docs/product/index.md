---
title: "Product documentation"
summary: "Current scope, delivery status and active plans."
tags: ["product", "status"]
area: "product"
status: "stable"
owner: "team-core"
version: "1.0"
last_reviewed: 2026-11-16
---

# Product documentation

CLPR is a deployed responsive web app with a Go API. Accounts are free.
Implementation, hosted verification, deployment and provider acceptance are
separate states; use the evidence for the revision being discussed.

## Maintained references

- [Development status and active plan](development-status.md)
- [Feature inventory and verification map](feature-inventory.md)
- [Launch scope and disabled capabilities](../LAUNCH_FEATURE_INVENTORY.md)
- [Separate native iOS and Android apps: planning](native-apps-plan.md)
- [Sign-in for the native apps: proposal](native-sign-in.md)
- [Feature guides](../features/index.md)
- [Architecture decisions](../adr/index.md)
- [API reference](../openapi/README.md)
- [Testing](../testing/TESTING.md)
- [Release evidence requirements](../../release-evidence/README.md)

## Planning ownership

[GitHub issues](https://github.com/subculture-collective/clpr/issues) and
[milestones](https://github.com/subculture-collective/clpr/milestones) hold current
work. Historical roadmap numbers, Q2 2025 targets and percentage-complete claims
are not a release schedule. Gitea mirrors code and still runs the homelab
release workflows; it is not the issue or PR editing master.

The November plan reduced the product, implemented countdowns/Shorts and added
streamer services. YouTube provider acceptance and a seven-day publishing run
remain open. The native apps in `apps/ios` and `apps/android` can browse without
an account; neither is released.
