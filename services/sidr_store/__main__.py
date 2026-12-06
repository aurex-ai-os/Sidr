"""Module entrypoint for `python -m sidr_store`."""

from __future__ import annotations

import sys

from . import main

if __name__ == "__main__":
    sys.exit(main())
