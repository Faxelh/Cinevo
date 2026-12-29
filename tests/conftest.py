"""Les tests trouvent le moteur et leurs aides, d'où qu'on les lance (GitHub compris)."""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "src")]

# La recherche quotidienne du moteur (en arrière-plan, sur Internet) démarrerait au milieu d'un autre test.
from faxel.core import engine_update  # noqa: E402

engine_update.check_later = lambda *_args, **_kwargs: None
