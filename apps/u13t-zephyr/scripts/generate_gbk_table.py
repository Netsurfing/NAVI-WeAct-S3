# SPDX-License-Identifier: Apache-2.0
"""Generate a compact GBK-to-Unicode table using Python's standard GBK codec."""

from pathlib import Path
import sys


def table_rows():
    trails = [*range(0x40, 0x7F), *range(0x80, 0xFF)]
    for lead in range(0x81, 0xFF):
        values = []
        for trail in trails:
            try:
                character = bytes((lead, trail)).decode("gbk")
            except UnicodeDecodeError:
                values.append("0x0000")
            else:
                values.append(f"0x{ord(character):04x}")
        for start in range(0, len(values), 12):
            yield "\t" + ", ".join(values[start:start + 12]) + ",\n"


Path(sys.argv[1]).write_text("".join(table_rows()), encoding="ascii")

