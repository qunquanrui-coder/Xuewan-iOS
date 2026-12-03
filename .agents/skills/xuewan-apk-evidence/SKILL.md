---
name: xuewan-apk-evidence
description: Inspect the verified LIGHTBOX Android sample and record manifest and protocol evidence for the Xuewan iOS port. Use for read-only APK analysis and isolated Android emulator tests.
---

# LIGHTBOX APK evidence

1. Read [the toolchain and upstream audit](../../../docs/reverse-skill.md). Identify the sample by version and the publisher's SHA-256 before comparing results.
2. Use the pinned project toolchain to decode the manifest. Run [the reviewed upstream manifest summarizer](scripts/manifest-summary.ps1) on that decoded XML. Use the checked-in APK inventory and the two independent decoders to distinguish declared Android components from classes visible in the outer DEX.
3. Use the [isolated emulator evidence](../../../tests/emulator-3.6.7.md) and the [protocol verifier](../../../protocol-verifier/README.md) to test observable behaviour. Limit active tests to the standalone fixture and AVD provided for this project.
4. Record tool versions, sample hash, outcome and limits in the project docs. Describe discovery, authorization, transfer and installation with separate evidence. Ship a client implementation only after the target firmware has a documented, user-authorized interface and the relevant test passes.

Upstream context and the imported helper's revision are in the project audit. Keep the router and system-wide bootstrap outside the skill path.
