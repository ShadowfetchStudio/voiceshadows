# VoiceShadows — Researched Enunciation & Calibration Scripts

To achieve a near-perfect voice clone with **Qwen3-TTS 1.7B Base**, your reference sample should be **12 to 25 seconds long**, recorded in a quiet room, with a **100% verbatim transcript**. The passages below are engineered to maximize phonetic coverage, consonant-cluster clarity, vowel diphthongs, and natural prosody within that optimal window.

---

## 1. Master Enunciation Calibration (Recommended — ~18 seconds)
*Designed specifically for zero-shot neural voice cloning. Packs all major English vowel diphthongs, voiced/unvoiced plosives (p/b, t/d, k/g), fricatives & sibilants (f/v, s/z, sh/zh, th), tricky consonant clusters (strengths, crisp, prism, sixth, rhythm), and four natural intonation contours (statement, comma pause, rising question, warm close).*

> When the crisp morning sunlight strikes glass prisms, vivid shades of azure, gold, and crimson shimmer through the quiet studio. Can you measure the exact rhythm, breadth, and strengths of a human voice? Pause briefly, breathe easily, and speak with warm, clear precision—every subtle inflection truly matters!

---

## 2. The Rainbow Passage — Core (Fairbanks Speech Pathology Standard — ~22 seconds)
*The gold-standard continuous narrative used by speech-language pathologists and acoustic labs to capture smooth coarticulation and North American English phoneme balance.*

> When the sunlight strikes raindrops in the air, they act like a prism and form a rainbow. The rainbow is a division of white light into many beautiful colors. These take the shape of a long round arch, with its path high above, and its two ends apparently beyond the horizon. There is, according to legend, a boiling pot of gold at one end.

---

## 3. Harvard Sentences — IEEE Phonetic List 1 (~24 seconds)
*Engineered by IEEE acousticians so each 10-sentence list matches the exact statistical phoneme distribution of spoken English.*

> The birch canoe slid on the smooth planks. Glue the sheet to the dark blue background. It's easy to tell the depth of a well. These days a chicken leg is a rare dish. Rice is often served in round bowls. The juice of lemons makes fine punch.

---

## 4. The Grandfather Passage — Consonant Clusters (~22 seconds)
*Targets hard consonant transitions, conversational pacing, nasal-to-plosive shifts, and vocal stability.*

> You wish to know all about my grandfather. Well, he is nearly ninety-three years old, yet he still thinks as swiftly as ever. He dresses himself in an old black frock coat, usually with several buttons missing. A long beard hangs from his face, down to his chest, giving him a venerable appearance.

---

## 5. Expressive & Dynamic Prosody Calibration (~18 seconds)
*Prevents flat or monotone clones by giving the model clear pitch movement, curiosity, emphasis, and grounded narrative tone.*

> Wait—did you hear how clean that studio recording sounded? That's the difference a calm, natural cadence makes. Instead of rushing through the syllables, let each phrase land with confidence, warmth, and effortless clarity. Once the model captures your true rhythm, every sentence sounds unmistakably like you.

---

## Recording & WAV Import Tips for Perfect Cloning
1. **Optimal length:** 12–25 seconds (hard limits: 3–45 seconds). If importing a longer WAV file, use VoiceShadows' built-in **Trim Start / End** controls to isolate the cleanest 15–20 second segment.
2. **Exact verbatim transcript:** The reference transcript must match *every single word* spoken in the clip (including contractions like "it's" or any stumble). Use **Auto-Transcribe** for imported WAVs, then proofread and fix any word mismatches.
3. **Mic technique:** Stay 6–8 inches from the mic, slightly off-axis to avoid plosive pops (`p`, `b`, `t`), targeting peaks between **-12 dBFS and -3 dBFS** without clipping.
4. **Natural enunciation:** Speak clearly in your real voice—do not over-articulate robotically, or the clone will copy that stiffness.
