"""Point d'entrée de Cinevo pour Windows (sert aussi à PyInstaller)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from cinevo_win.app import main  # noqa: E402

sys.exit(main())
