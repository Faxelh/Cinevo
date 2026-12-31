"""Extra : calculer son IMC. La taille est retenue sur cet appareil, le poids ne l'est jamais."""

from PySide6.QtCore import QLocale, QPointF, QRectF, QSettings, Qt
from PySide6.QtGui import QColor, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QLineEdit, QPushButton, QVBoxLayout, QWidget

from faxel.core import bmi

from .. import theme
from ..i18n import L

COLORS = ("#3B82F6", "#22C55E", "#F97316", "#EF4444")


def number(text):
    try:
        return float(text.strip().replace(",", "."))
    except ValueError:
        return None


class _Gauge(QWidget):
    def __init__(self):
        super().__init__()
        self.value = None
        self.setFixedHeight(24)

    def show_value(self, value):
        self.value = value
        self.update()

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        bar = QRectF(0, 7, self.width(), 10)
        path = QPainterPath()
        path.addRoundedRect(bar, 5, 5)
        painter.setClipPath(path)
        edges = [0, *(bmi.place(limit) for limit in bmi.LIMITS), 1]
        for i, color in enumerate(COLORS):
            painter.fillRect(QRectF(bar.width() * edges[i], 7, bar.width() * (edges[i + 1] - edges[i]) + 1, 10), QColor(color))
        painter.setClipping(False)
        if self.value is not None:
            painter.setPen(QPen(QColor(theme.colors()["text"]), 3))
            painter.setBrush(self.palette().window())
            painter.drawEllipse(QPointF(11 + (self.width() - 22) * bmi.place(self.value), 12), 9, 9)
        painter.end()


class BodyMassDialog(QDialog):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowTitle(L("Calculer mon IMC"))
        self.setFixedWidth(440)
        american = QLocale.system().measurementSystem() == QLocale.MeasurementSystem.ImperialUSSystem
        self.imperial = QSettings().value("bodyImperial", american, type=bool)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 20, 24, 20)
        layout.setSpacing(12)
        title = QLabel(L("Calculer mon IMC"))
        title.setObjectName("section")
        layout.addWidget(title)
        row = QHBoxLayout()
        self.units = {}
        for kind, text in ((False, L("cm et kg")), (True, L("pieds et livres"))):
            button = QPushButton(text)
            button.setCheckable(True)
            button.setMinimumHeight(38)
            button.setStyleSheet(theme.toggle())
            button.clicked.connect(lambda _c=False, k=kind: self.set_units(k))
            row.addWidget(button)
            self.units[kind] = button
        layout.addLayout(row)
        self.height_box, self.inches_box, self.weight_box = QLineEdit(), QLineEdit(), QLineEdit()
        self.height_unit, self.inches_unit, self.weight_unit = QLabel(), QLabel(L("pouces")), QLabel()
        first = QHBoxLayout()
        first.addWidget(QLabel(L("Votre taille")), 1)
        for widget in (self.height_box, self.height_unit, self.inches_box, self.inches_unit):
            first.addWidget(widget)
        second = QHBoxLayout()
        second.addWidget(QLabel(L("Votre poids")), 1)
        second.addWidget(self.weight_box)
        second.addWidget(self.weight_unit)
        for box in (self.height_box, self.inches_box, self.weight_box):
            box.setFixedWidth(80)
            box.setMaxLength(6)
            box.setAlignment(Qt.AlignmentFlag.AlignRight)
            box.textEdited.connect(self.compute)
        layout.addLayout(first)
        layout.addLayout(second)
        layout.addWidget(self._small(L("Votre taille est retenue sur cet appareil. Votre poids n'est jamais enregistré.")))
        self.value = QLabel()
        self.value.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.value.setStyleSheet("font-size:40px; font-weight:700;")
        self.name = QLabel()
        self.name.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.gauge = _Gauge()
        self.range = self._small("")
        self.range.setAlignment(Qt.AlignmentFlag.AlignCenter)
        for widget in (self.value, self.name, self.gauge, self.range):
            layout.addWidget(widget)
        layout.addWidget(self._small(L("L'IMC est un repère pour les adultes, pas un diagnostic. Il ne convient pas aux moins de 18 ans, pendant une grossesse, ni aux personnes très musclées. Pour une question de santé, parlez-en à un médecin.")))
        self.set_units(self.imperial, keep=False)
        (self.weight_box if self.height_box.text() else self.height_box).setFocus()

    @staticmethod
    def _small(text):
        label = QLabel(text)
        label.setObjectName("subtitle")
        label.setWordWrap(True)
        return label

    def set_units(self, imperial, keep=True):
        self.imperial = imperial
        if keep:
            QSettings().setValue("bodyImperial", imperial)
        for kind, button in self.units.items():
            button.setChecked(kind == imperial)
        saved = QSettings().value("bodyHeight", 0.0, type=float)
        total = round(saved / bmi.INCH)
        self.height_box.setText("" if not saved else str(total // 12) if imperial else str(round(saved)))
        self.inches_box.setText("" if not saved else str(total % 12))
        self.weight_box.clear()
        self.height_unit.setText(L("pieds") if imperial else "cm")
        self.weight_unit.setText("lb" if imperial else "kg")
        self.inches_box.setVisible(imperial)
        self.inches_unit.setVisible(imperial)
        self.compute()

    def compute(self, _text=None):
        height, weight = number(self.height_box.text()), number(self.weight_box.text())
        if height is not None and self.imperial:
            height = (height * 12 + (number(self.inches_box.text()) or 0)) * bmi.INCH
        if weight is not None and self.imperial:
            weight *= bmi.POUND
        if height is not None and bmi.HEIGHTS[0] <= height <= bmi.HEIGHTS[1]:
            QSettings().setValue("bodyHeight", height)
        value = bmi.index(height, weight) if height is not None and weight is not None else None
        for widget in (self.value, self.name, self.gauge):
            widget.setVisible(value is not None)
        self.range.setText("" if height is None or weight is None else L("Vérifiez la taille et le poids."))
        if value is not None:
            kind = bmi.category(value)
            self.value.setText(QLocale().toString(value, "f", 1))
            self.name.setText((L("Poids insuffisant"), L("Corpulence normale"), L("Surpoids"), L("Obésité"))[kind])
            self.name.setStyleSheet(f"color:{COLORS[kind]}; font-size:15px; font-weight:600;")
            self.gauge.show_value(value)
            low, high = (f"{round(kilos / bmi.POUND if self.imperial else kilos)} {'lb' if self.imperial else 'kg'}" for kilos in bmi.usual(height))
            self.range.setText(L("Pour votre taille, la zone normale va de {low} à {high}.", low=low, high=high))
        self.range.setVisible(bool(self.range.text()))
        self.adjustSize()
