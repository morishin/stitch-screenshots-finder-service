#!/usr/bin/env python3
"""Embed scripts/service.sh into the Automator workflow's Run Shell Script action."""
import plistlib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
script = (root / "scripts/service.sh").read_text()
path = root / "Stitch Screenshots.workflow/Contents/document.wflow"
doc = plistlib.loads(path.read_bytes())
action = doc["actions"][0]["action"]
action["ActionParameters"]["COMMAND_STRING"] = script
action["arguments"]["4"]["default value"] = script
path.write_bytes(plistlib.dumps(doc))
