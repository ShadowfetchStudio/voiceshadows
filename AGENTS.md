# VoiceShadows development loop

For each fix or upgrade, read docs/LEARNING.md and identify the affected paths in the Swift app and Python engine. Reproduce the issue or measure a baseline with synthetic data. Add a regression test for the behavior, implement the change, and run the focused test and ./scripts/check.sh. Include --model when changing generation or model dependencies on a configured Mac. If a check fails, use the result to refine the change and repeat. Record the outcome, remaining gaps and next useful check in docs/LEARNING.md.

Keep voice recordings, transcripts, model weights and local diagnostics out of Git and test reports. Use synthetic audio or the existing test fixture. Follow the parent workspace rules.

Shared agent notes (profile, architecture, known issues, backlog, handoff) are in `.ai-learning/`. Start with `.ai-learning/SESSION_HANDOFF.md`.
