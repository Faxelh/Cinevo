"""Indice de masse corporelle (adultes) : calcul, catégorie et repère de poids pour une taille.

Seuils de l'Organisation mondiale de la santé. Les versions iPhone (BodyMassView.swift) et Android
(BodyMass.kt) font le même calcul.
"""

LIMITS = (18.5, 25.0, 30.0)
HEIGHTS = (100.0, 250.0)     # cm
WEIGHTS = (20.0, 400.0)      # kg
SCALE = (15.0, 40.0)         # bornes de la jauge
POUND = 0.45359237
INCH = 2.54


def index(height, weight):
    """IMC arrondi à une décimale, ou None si la taille (cm) ou le poids (kg) ne sont pas plausibles."""
    if not (HEIGHTS[0] <= height <= HEIGHTS[1] and WEIGHTS[0] <= weight <= WEIGHTS[1]):
        return None
    metres = height / 100
    return int(weight / (metres * metres) * 10 + 0.5) / 10


def category(value):
    """0 : insuffisant, 1 : normal, 2 : surpoids, 3 : obésité. La valeur affichée décide."""
    return sum(value >= limit for limit in LIMITS)


def usual(height):
    """Poids (kg) entre lesquels l'IMC est dans la zone normale, pour une taille en cm."""
    square = (height / 100) ** 2
    return LIMITS[0] * square, 24.9 * square


def place(value):
    """Position sur la jauge, de 0 à 1."""
    return min(1.0, max(0.0, (value - SCALE[0]) / (SCALE[1] - SCALE[0])))
