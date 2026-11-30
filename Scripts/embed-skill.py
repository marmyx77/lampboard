#!/usr/bin/env python3
"""Writes the agents' manual into the Swift source `lampd` carries it in.

`docs/09-registro-for-agents.md` is the one to edit; `lampd skill` and every run
the executor starts read the copy in the binary. `AgentManualSuite` holds the two
to the same bytes:  python3 Scripts/embed-skill.py
"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
text = open(os.path.join(ROOT, 'docs/09-registro-for-agents.md'), encoding='utf-8').read()
if '"""#' in text or '\\#(' in text:
    sys.exit('the manual holds """# or \\#(: it cannot be a #"""…"""# string')
body = ('import Foundation\n\nextension AgentManual {\n\n'
        '    /// `docs/09-registro-for-agents.md`.\n'
        '    /// Written by `Scripts/embed-skill.py` from the repository\'s copy: edit that one.\n'
        '    public static let text = #"""\n' + text.rstrip('\n') + '\n"""#\n}\n')
open(os.path.join(ROOT, 'Sources/LampBoardCore/Manual/AgentManualText.swift'), 'w', encoding='utf-8').write(body)
