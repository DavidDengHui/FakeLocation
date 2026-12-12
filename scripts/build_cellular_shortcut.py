#!/usr/bin/env python3
"""Emits two unsigned single-action shortcuts; sign each with:
shortcuts sign --mode anyone -i <unsigned> -o FakeLocation/Resources/<name>.shortcut
Single-action workflows avoid conditional-encoding drift across iOS versions.
"""
import plistlib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
out_dir = root / "build"
out_dir.mkdir(parents=True, exist_ok=True)

for name, on in (("FakeLocationCellularOff", False), ("FakeLocationCellularOn", True)):
    workflow = {
        "WFWorkflowName": name,
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowClientVersion": "2302.0.4",
        "WFWorkflowIcon": {
            "WFWorkflowIconStartColor": 4282601983,
            "WFWorkflowIconGlyphNumber": 59771,
        },
        "WFWorkflowActions": [
            {
                "WFWorkflowActionIdentifier": "is.workflow.actions.cellulardata.set",
                "WFWorkflowActionParameters": {"OnValue": on},
            }
        ],
    }
    out = out_dir / f"{name}-unsigned.shortcut"
    with out.open("wb") as handle:
        plistlib.dump(workflow, handle)
    print(out)
