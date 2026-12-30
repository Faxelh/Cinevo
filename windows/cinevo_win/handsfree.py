"""Mains libres dans le lecteur vidéo : « cinéma, pause ». Reconnu par Windows sur ce PC, sans Internet, rien n'est enregistré.
Le micro n'est ouvert que si la fonction est allumée et le lecteur affiché ; un repère le montre."""

import logging
import sys

from PySide6.QtCore import QObject, QSettings, Signal

from faxel.core import orders

log = logging.getLogger("cinevo.mainslibres")


def language():
    from . import i18n
    return i18n.code() if i18n.code() in orders.WORDS else "en"


class HandsFree(QObject):
    said = Signal(str, str)                 # ordre, phrase entendue
    changed = Signal(bool)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.listening, self._engine, self.problem = False, None, ""

    @staticmethod
    def on():
        return QSettings().value("handsFree", False, type=bool)

    def start(self):
        """Vrai si le micro écoute. Sinon `problem` dit pourquoi : « langue » ou « micro »."""
        if self.listening or not self.on():
            return self.listening
        self.problem = "langue"
        if not sys.platform.startswith("win"):
            return False
        try:
            import clr
            clr.AddReference("System.Speech")
            from System import Array, String
            from System.Speech import Recognition
            wanted = language()
            info = next((r for r in Recognition.SpeechRecognitionEngine.InstalledRecognizers() if str(r.Culture.TwoLetterISOLanguageName) == wanted), None)
            if info is None:
                return False
            engine = Recognition.SpeechRecognitionEngine(info)
            builder = Recognition.GrammarBuilder()
            builder.Culture = info.Culture
            builder.Append(Recognition.Choices(Array[String](orders.phrases(wanted))))
            engine.LoadGrammar(Recognition.Grammar(builder))
            self.problem = "micro"
            engine.SetInputToDefaultAudioDevice()
            engine.SpeechRecognized += self._heard
            engine.RecognizeAsync(Recognition.RecognizeMode.Multiple)
        except Exception as error:  # noqa: BLE001 — pas de micro, ou reconnaissance vocale absente de ce Windows
            log.info("Mains libres indisponible : %s", error)
            return False
        self._engine, self.listening, self.problem = engine, True, ""
        self.changed.emit(True)
        return True

    def _heard(self, _sender, event):
        """Appelé par Windows dans un autre fil : l'ordre passe par un signal."""
        try:
            text, sure = str(event.Result.Text), float(event.Result.Confidence)
        except Exception:  # noqa: BLE001
            return
        found = orders.parse(text, language())
        if found and sure >= 0.6 and self.listening:
            self.said.emit(found[0], text)

    def stop(self):
        engine, self._engine = self._engine, None
        if engine is not None:
            try:
                engine.RecognizeAsyncCancel()
                engine.Dispose()
            except Exception:  # noqa: BLE001
                pass
        if self.listening:
            self.listening = False
            self.changed.emit(False)
