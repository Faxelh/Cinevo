"""Thème clair / sombre / système et couleur d'accent, comme sur iPhone."""

from PySide6.QtCore import QPointF, QSettings, Qt
from PySide6.QtGui import QColor, QFont, QGuiApplication, QPainter, QPalette, QPen, QPixmap

ACCENTS = ["#14B8A6", "#3B82F6", "#8B5CF6", "#EC4899", "#F97316", "#22C55E", "#EF4444", "#EAB308"]

# Glyphes de la police d'icônes de Windows (Segoe Fluent Icons / Segoe MDL2 Assets).
ICON = {
    "home": "\uE80F", "download": "\uE896", "library": "\uE8F1", "globe": "\uE774", "settings": "\uE713",
    "play": "\uE768", "pause": "\uE769", "prev": "\uE892", "next": "\uE893", "volume": "\uE767",
    "mute": "\uE74F", "full": "\uE740", "exitfull": "\uE73F", "search": "\uE721", "heart": "\uEB51",
    "heartfill": "\uEB52", "delete": "\uE74D", "folder": "\uE8B7", "refresh": "\uE72C", "back": "\uE72B",
    "forward": "\uE72A", "close": "\uE711", "lock": "\uE72E", "cc": "\uE7F0", "shuffle": "\uE8B1",
    "repeat": "\uE8EE", "repeatone": "\uE8ED", "add": "\uE710", "music": "\uE8D6", "video": "\uE714",
    "up": "\uE70E", "down": "\uE70D", "magic": "\uE945", "infinity": "\uE895", "list": "\uEA37",
    "check": "\uE73E", "block": "\uE733", "link": "\uE71B", "paste": "\uE77F", "speed": "\uEC4A", "star": "\uE734",
}


def icon_font(size=16):
    font = QFont("Segoe Fluent Icons")
    font.setStyleHint(QFont.StyleHint.Fantasy)
    font.setFamilies(["Segoe Fluent Icons", "Segoe MDL2 Assets"])
    font.setPixelSize(size)
    return font


def accent():
    value = QSettings().value("accent", ACCENTS[0])
    return value if QColor(value).isValid() else ACCENTS[0]


def toggle():
    """Bouton à deux états : bien visible quand il est choisi."""
    return f"QPushButton:checked {{ background:{accent()}; border-color:{accent()}; color:white; font-weight:600; }}"


def mode():
    return QSettings().value("theme", "system")


def is_dark():
    choice = mode()
    if choice == "dark":
        return True
    if choice == "light":
        return False
    try:
        return QGuiApplication.styleHints().colorScheme() == Qt.ColorScheme.Dark
    except AttributeError:
        return True


def colors():
    dark = is_dark()
    return {
        "bg": "#0E0F13" if dark else "#F4F5F8",
        "surface": "#17191F" if dark else "#FFFFFF",
        "surface2": "#20232B" if dark else "#ECEEF3",
        "text": "#F2F3F5" if dark else "#14161B",
        "muted": "#9A9AA8" if dark else "#5F6270",
        "border": "#2A2D36" if dark else "#DADDE5",
        "accent": accent(),
        "danger": "#EF4444",
        "dark": dark,
    }


def _arrow(name, color, up=False, tick=False):
    """Petite flèche (ou coche) dessinée : Qt n'en montre pas quand un style est appliqué."""
    import os
    from .engine import cache_dir
    path = os.path.join(cache_dir(), f"{name}-{color.lstrip('#')}.png")
    if not os.path.exists(path):
        os.makedirs(cache_dir(), exist_ok=True)
        pixmap = QPixmap(40, 40)
        pixmap.fill(Qt.GlobalColor.transparent)
        painter = QPainter(pixmap)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(QPen(QColor(color), 5, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
        top, tip = (26, 14) if up else (14, 26)
        painter.drawPolyline([QPointF(9, 21), QPointF(17, 29), QPointF(31, 12)] if tick
                             else [QPointF(8, top), QPointF(20, tip), QPointF(32, top)])
        painter.end()
        pixmap.save(path)
    return path.replace("\\", "/")


def apply(app):
    c = colors()
    down, up = _arrow("bas", c["muted"]), _arrow("haut", c["muted"], up=True)
    tick = _arrow("coche", "#FFFFFF", tick=True)
    tint = QColor(c["accent"])
    soft = f"rgba({tint.red()},{tint.green()},{tint.blue()},0.16)"
    palette = QPalette()
    palette.setColor(QPalette.ColorRole.Window, QColor(c["bg"]))
    palette.setColor(QPalette.ColorRole.WindowText, QColor(c["text"]))
    palette.setColor(QPalette.ColorRole.Base, QColor(c["surface"]))
    palette.setColor(QPalette.ColorRole.AlternateBase, QColor(c["surface2"]))
    palette.setColor(QPalette.ColorRole.Text, QColor(c["text"]))
    palette.setColor(QPalette.ColorRole.Button, QColor(c["surface2"]))
    palette.setColor(QPalette.ColorRole.ButtonText, QColor(c["text"]))
    palette.setColor(QPalette.ColorRole.Highlight, QColor(c["accent"]))
    palette.setColor(QPalette.ColorRole.HighlightedText, QColor("#FFFFFF"))
    palette.setColor(QPalette.ColorRole.ToolTipBase, QColor(c["surface2"]))
    palette.setColor(QPalette.ColorRole.ToolTipText, QColor(c["text"]))
    palette.setColor(QPalette.ColorRole.PlaceholderText, QColor(c["muted"]))
    app.setPalette(palette)
    app.setStyleSheet(f"""
        QWidget {{ font-family: "Segoe UI Variable", "Segoe UI", sans-serif; font-size: 14px; color: {c['text']}; }}
        QMainWindow, #page {{ background: {c['bg']}; }}
        #sidebar {{ background: {c['surface']}; border-right: 1px solid {c['border']}; }}
        #navButton {{ text-align: left; padding: 10px 14px; border: none; border-radius: 10px; background: transparent; }}
        #navButton:hover {{ background: {c['surface2']}; }}
        #navButton:checked {{ background: {soft}; color: {c['accent']}; font-weight: 600; }}
        #title {{ font-size: 26px; font-weight: 700; }}
        #subtitle {{ color: {c['muted']}; }}
        #card {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 14px; }}
        QLineEdit, QComboBox, QSpinBox, QPlainTextEdit {{ background: {c['surface']}; border: 1px solid {c['border']};
            border-radius: 9px; padding: 7px 10px; selection-background-color: {c['accent']}; }}
        QComboBox::drop-down {{ border: none; width: 32px; }}
        QComboBox::down-arrow {{ image: url("{down}"); width: 14px; height: 14px; }}
        QDoubleSpinBox {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 9px; padding: 7px 10px; }}
        QComboBox QAbstractItemView {{ background: {c['surface']}; border: 1px solid {c['border']}; selection-background-color: {c['surface2']}; selection-color: {c['text']}; }}
        QAbstractSpinBox::up-button, QAbstractSpinBox::down-button {{ border: none; width: 26px; background: transparent; }}
        QAbstractSpinBox::up-arrow {{ image: url("{up}"); width: 11px; height: 11px; }}
        QAbstractSpinBox::down-arrow {{ image: url("{down}"); width: 11px; height: 11px; }}
        QLineEdit:focus, QComboBox:focus, QPlainTextEdit:focus {{ border: 1px solid {c['accent']}; }}
        QPushButton {{ background: {c['surface2']}; border: 1px solid {c['border']}; border-radius: 9px; padding: 7px 14px; }}
        QPushButton:hover {{ border: 1px solid {c['accent']}; }}
        QPushButton:disabled {{ color: {c['muted']}; }}
        QPushButton#updatePill {{ background: qlineargradient(x1:0, y1:0, x2:1, y2:1, stop:0 {c['accent']}, stop:1 #6D28D9);
            color: white; border: none; border-radius: 12px; padding: 9px 10px; font-weight: 600; text-align: left; }}
        QPushButton#updatePill:hover {{ background: {c['accent']}; }}
        QPushButton#primary {{ background: {c['accent']}; color: white; border: none; font-weight: 600; }}
        QPushButton#primary:hover {{ border: 2px solid {c['text']}; }}
        QPushButton#primary:disabled {{ background: {c['surface2']}; color: {c['muted']}; }}
        QPushButton#chip {{ border-radius: 17px; padding: 8px 16px; font-weight: 600; }}
        QPushButton#chip:checked {{ background: {c['accent']}; border: 1px solid {c['accent']}; color: white; }}
        QPushButton#site {{ background: {c['surface']}; border-radius: 12px; padding: 7px 14px 7px 8px; font-weight: 600; }}
        QPushButton#site:hover {{ background: {c['surface2']}; }}
        #hero {{ border-radius: 18px; border: 1px solid {c['border']};
            background: qlineargradient(x1:0, y1:0, x2:1, y2:1, stop:0 {soft}, stop:0.6 {c['surface']}, stop:1 {c['surface']}); }}
        #hero QLineEdit {{ font-size: 16px; padding: 12px 14px; border-radius: 12px; background: {c['bg']}; }}
        #drop {{ background: {c['surface']}; border: 2px dashed {c['border']}; border-radius: 16px; }}
        #drop[over="true"] {{ border: 2px dashed {c['accent']}; background: {soft}; }}
        #tabStrip, #browserBar, #browserFoot {{ background: {c['surface']}; }}
        #browserFoot {{ border-top: 1px solid {c['border']}; }}
        QToolButton#siteTile {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 16px; padding: 10px 6px; font-weight: 600; color: {c['text']}; }}
        QToolButton#siteTile:hover {{ background: {c['surface2']}; border: 1px solid {c['accent']}; }}
        #browserBar {{ border-bottom: 1px solid {c['border']}; }}
        #browserTabs {{ background: transparent; }}
        #browserTabs::tab {{ background: transparent; color: {c['muted']}; padding: 8px 12px; margin-right: 3px;
            border: none; border-top-left-radius: 10px; border-top-right-radius: 10px; min-width: 90px; max-width: 200px; }}
        #browserTabs::tab:selected {{ background: {c['surface2']}; color: {c['text']}; border: none; font-weight: 600; }}
        #browserTabs::tab:hover:!selected {{ background: {c['bg']}; }}
        #settingsNav {{ background: transparent; border: none; outline: none; }}
        #settingsNav::item {{ border-radius: 12px; padding: 0 12px; margin-bottom: 4px; color: {c['text']}; }}
        #settingsNav::item:hover {{ background: {c['surface']}; }}
        #settingsNav::item:selected {{ background: {soft}; color: {c['accent']}; font-weight: 600; }}
        QPushButton#dayHead {{ background: transparent; border: none; border-radius: 16px; text-align: left; padding: 0; }}
        QPushButton#dayHead:hover {{ background: {c['surface2']}; }}
        QToolButton#tabClose {{ background: transparent; border: none; border-radius: 10px; padding: 0; color: {c['muted']}; }}
        QToolButton#tabClose:hover {{ background: {c['border']}; color: {c['text']}; }}
        #address {{ border-radius: 18px; padding: 8px 16px; background: {c['bg']}; }}
        QPushButton#tile {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 16px;
            text-align: left; padding: 12px 14px; font-size: 15px; font-weight: 600; }}
        QPushButton#tile:hover {{ background: {c['surface2']}; border: 1px solid {c['accent']}; }}
        #notice {{ background: {soft}; border-bottom: 1px solid {c['border']}; }}
        QScrollArea {{ background: transparent; border: none; }}
        #section {{ font-size: 17px; font-weight: 700; }}
        QPushButton#danger {{ background: transparent; color: {c['danger']}; }}
        QToolButton {{ background: transparent; border: none; border-radius: 8px; padding: 6px; }}
        QToolButton:hover {{ background: {c['surface2']}; }}
        QListWidget, QListView, QTreeWidget, QTableWidget {{ background: transparent; border: none; outline: none; }}
        QListWidget::item {{ border-radius: 10px; padding: 4px; }}
        QListWidget::item:selected {{ background: {c['surface2']}; color: {c['text']}; }}
        QTabBar::tab {{ background: transparent; padding: 8px 16px; border: none; color: {c['muted']}; }}
        QTabBar::tab:selected {{ color: {c['accent']}; border-bottom: 2px solid {c['accent']}; font-weight: 600; }}
        QTabWidget::pane {{ border: none; }}
        QProgressBar {{ background: {c['surface2']}; border: none; border-radius: 4px; height: 8px; text-align: center; }}
        QProgressBar::chunk {{ background: {c['accent']}; border-radius: 4px; }}
        QSlider::groove:horizontal {{ height: 5px; background: {c['surface2']}; border-radius: 2px; }}
        QSlider::sub-page:horizontal {{ background: {c['accent']}; border-radius: 2px; }}
        QSlider::handle:horizontal {{ background: white; width: 14px; margin: -5px 0; border-radius: 7px; }}
        QScrollBar:vertical {{ background: transparent; width: 10px; }}
        QScrollBar::handle:vertical {{ background: {c['border']}; border-radius: 5px; min-height: 30px; }}
        QScrollBar::add-line, QScrollBar::sub-line {{ height: 0; }}
        QMenu {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 10px; padding: 6px; }}
        QMenu::item {{ padding: 7px 22px; border-radius: 6px; }}
        QMenu::item:selected {{ background: {c['surface2']}; }}
        QCheckBox::indicator, QListWidget::indicator, QTreeWidget::indicator {{ width: 18px; height: 18px; border-radius: 6px;
            border: 1px solid {c['muted']}; background: {c['surface']}; }}
        QCheckBox::indicator:checked, QListWidget::indicator:checked, QTreeWidget::indicator:checked {{ border: 1px solid {c['accent']};
            background: {c['accent']}; image: url("{tick}"); }}
        QTreeWidget::indicator:indeterminate {{ border: 1px solid {c['accent']}; background: {soft}; }}
        QTreeWidget {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 12px; padding: 6px; outline: none; }}
        QTreeWidget::item {{ padding: 6px 2px; }}
        QDateTimeEdit {{ background: {c['surface']}; border: 1px solid {c['border']}; border-radius: 9px; padding: 7px 10px; }}
        QDateTimeEdit::drop-down {{ border: none; width: 28px; }}
        QDateTimeEdit::down-arrow {{ image: url("{down}"); width: 13px; height: 13px; }}
        #toast {{ background: {c['surface2']}; border: 1px solid {c['border']}; border-radius: 12px; padding: 10px 16px; }}
    """)
