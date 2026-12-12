#!/usr/bin/env python3
"""Emits the unsigned CellularData.shortcut workflow; sign it with:
shortcuts sign --mode anyone -i <unsigned> -o FakeLocation/Resources/CellularData.shortcut
One shortcut: If Shortcut Input equals "off" -> Set Cellular Data off, else on.
"""
import plistlib
import uuid
from pathlib import Path

root = Path(__file__).resolve().parent.parent
grouping = str(uuid.uuid4()).upper()

actions = [
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
        "WFWorkflowActionParameters": {
            "GroupingIdentifier": grouping,
            "WFControlFlowMode": 0,
            "WFCondition": "Equals",
            "WFConditionalActionString": "off",
        },
    },
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.cellulardata.set",
        "WFWorkflowActionParameters": {"OnValue": False},
    },
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
        "WFWorkflowActionParameters": {
            "GroupingIdentifier": grouping,
            "WFControlFlowMode": 1,
        },
    },
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.cellulardata.set",
        "WFWorkflowActionParameters": {"OnValue": True},
    },
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
        "WFWorkflowActionParameters": {
            "GroupingIdentifier": grouping,
            "WFControlFlowMode": 2,
        },
    },
]

workflow = {
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowClientVersion": "2302.0.4",
    "WFWorkflowIcon": {
        "WFWorkflowIconStartColor": 4282601983,
        "WFWorkflowIconGlyphNumber": 59771,
    },
    "WFWorkflowInputClasses": ["WFStringContentItem"],
    "WFWorkflowActions": actions,
}

out = root / "build" / "CellularData-unsigned.shortcut"
out.parent.mkdir(parents=True, exist_ok=True)
with out.open("wb") as handle:
    plistlib.dump(workflow, handle)
print(out)
