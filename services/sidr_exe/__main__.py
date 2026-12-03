"""Module entrypoint for `python -m sidr_exe`."""

from __future__ import annotations

import sys

from .manager import main

if __name__ == "__main__":
    sys.exit(main())
