"""Les tests trouvent le moteur et leurs aides, d'où qu'on les lance (GitHub compris)."""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "src")]
