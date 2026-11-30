# Skills carried

The skills the team templates cite, in the catalog's layout
(`catalog/<bundled|optional>/<category>/<slug>/SKILL.md`). They are adapted from Paperclip's
skills catalog (MIT, Copyright (c) 2025 Paperclip AI; `Ported/PAPERCLIP.md`): its own keys,
words and commands are gone, and what asks the person goes through `lampd item`. `wireframe`
carries its text alone, without Paperclip's viewer page, references and publishing.

`Scripts/carry-skills.py` writes `Sources/LampBoardCore/Catalog/CarriedSkills.swift` from them;
the suite fails when they differ.
