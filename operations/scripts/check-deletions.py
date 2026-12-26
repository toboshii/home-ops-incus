#!/usr/bin/env python3
"""Usage: tofu show -json PLAN | check-deletions.py [APPROVED_ADDRESS...]"""

import json
import sys

# A deletion takes the data and its snapshots with it. prevent_destroy is lost with the resource block.
PROTECTED_TYPES = {"incus_project", "incus_storage_pool", "incus_storage_volume"}


def deletions(plan):
    return sorted(
        {
            change["address"]
            for change in plan.get("resource_changes", [])
            if change["type"] in PROTECTED_TYPES
            and "delete" in change["change"]["actions"]
        }
    )


def main():
    blocked = [
        address
        for address in deletions(json.load(sys.stdin))
        if address not in sys.argv[1:]
    ]
    if blocked:
        print("Not applied: these deletions need approval", file=sys.stderr)
        print("\n".join(blocked))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
