"""IMC : calcul, catégories, et mêmes seuils sur les trois systèmes."""
import re
from pathlib import Path

from faxel.core import bmi

ROOT = Path(__file__).resolve().parent.parent


def test_index():
    assert bmi.index(175, 70) == 22.9
    assert bmi.index(5 * 12 * bmi.INCH + 9 * bmi.INCH, 154 * bmi.POUND) == 22.7


def test_refuses_impossible_values():
    assert bmi.index(1.75, 70) is None      # taille tapée en mètres
    assert bmi.index(175, 0) is None
    assert bmi.index(400, 70) is None


def test_categories_follow_the_number_shown():
    assert [bmi.category(v) for v in (18.4, 18.5, 24.9, 25.0, 29.9, 30.0)] == [0, 1, 1, 2, 2, 3]


def test_usual_weights_are_in_the_normal_zone():
    for height in (150, 165, 175, 198):
        low, high = bmi.usual(height)
        assert bmi.category(bmi.index(height, low)) == 1
        assert bmi.category(bmi.index(height, high)) == 1


def test_gauge():
    assert bmi.place(10) == 0 and bmi.place(60) == 1 and bmi.place(27.5) == 0.5


def test_same_numbers_on_phones():
    for name in ("ios/Sources/Views/BodyMassView.swift", "android/app/src/main/java/com/faxel/app/ui/BodyMass.kt"):
        text = (ROOT / name).read_text(encoding="utf-8")
        numbers = set(re.findall(r"\d+\.\d+", text))
        assert {"18.5", "25.0", "30.0", "24.9", "15.0", "40.0", "100.0", "250.0", "20.0", "400.0", "0.45359237", "2.54"} <= numbers, name
