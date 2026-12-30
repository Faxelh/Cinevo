"""« Voix claire » : dialogues renforcés, sons forts adoucis, pendant la lecture seulement ; le fichier n'est jamais modifié.
Mêmes réglages que VoiceFilter.swift.

Qt donne le son décodé au fil de la lecture (QAudioBufferOutput, Qt 6.8) : il est traité ici puis joué à la place du son d'origine."""

import math

import numpy

CURVE = ((-60.0, 0.0), (-45.0, 8.0), (-28.0, 8.0), (0.0, -6.0))
TAPS = 511


def gain_at(level):
    """Gain (dB) selon le niveau (dB) : le souffle n'est pas monté, les voix faibles gagnent 8 dB, les sons forts en perdent."""
    return float(numpy.interp(level, [p[0] for p in CURVE], [p[1] for p in CURVE]))


def _tone(rate):
    """Filtre : +4 dB autour de 2,5 kHz (les consonnes), -4 dB sous 120 Hz (les grondements)."""
    freq = numpy.fft.rfftfreq(TAPS + 1, 1 / rate)
    octaves = numpy.log2(numpy.maximum(freq, 1) / 2500)
    shape = 4 * numpy.exp(-(octaves / 1.1) ** 2) - 4 / (1 + (freq / 120) ** 4)
    kernel = numpy.roll(numpy.fft.irfft(10 ** (shape / 20)), TAPS // 2)[:TAPS]
    return (kernel * numpy.hanning(TAPS + 2)[1:-1]).astype(numpy.float32)


class Filter:
    def __init__(self, rate, channels):
        self.rate, self.channels = rate, channels
        self.kernel = _tone(rate)
        self.tail = numpy.zeros((TAPS - 1, channels), numpy.float32)
        self.power, self.gain = 0.0, 1.0
        self.step = max(16, rate // 200)             # niveau relu toutes les 5 ms

    def process(self, sound):
        """`sound` : (échantillons, canaux) en float32. Renvoie le son traité, de même taille."""
        if not len(sound):
            return sound
        joined = numpy.concatenate((self.tail, sound))
        self.tail = joined[-(TAPS - 1):].copy()
        out = numpy.stack([numpy.convolve(joined[:, c], self.kernel, "valid") for c in range(self.channels)], axis=1)
        loud = (out * out).max(axis=1)
        gains = numpy.empty(len(out), numpy.float32)
        for start in range(0, len(out), self.step):
            part = loud[start:start + self.step]
            level = float(part.mean())
            keep = math.exp(-len(part) / ((0.010 if level > self.power else 0.250) * self.rate))
            self.power = keep * self.power + (1 - keep) * level
            target = 10 ** (gain_at(10 * math.log10(self.power * 2 + 1e-9)) / 20)
            gains[start:start + len(part)] = numpy.linspace(self.gain, target, len(part), endpoint=False)
            self.gain = target
        out = out * gains[:, None]
        size = numpy.abs(out)                         # jamais de saturation : la fin de course est arrondie
        return numpy.where(size <= 0.8, out, numpy.sign(out) * (0.8 + 0.19 * numpy.tanh((size - 0.8) / 0.19))).astype(numpy.float32)


class ClearVoice:
    """Branche le filtre sur un QMediaPlayer. Éteint : rien n'est branché, le son d'origine joue comme avant."""

    def __init__(self, player, output):
        self.player, self.output = player, output
        self.buffer = self.sink = self.device = self.filter = None
        self.active = False

    @staticmethod
    def available():
        try:
            from PySide6.QtMultimedia import QAudioBufferOutput, QMediaDevices  # noqa: F401
        except ImportError:
            return False
        return not QMediaDevices.defaultAudioOutput().isNull()

    def set(self, on):
        """Vrai si « Voix claire » joue maintenant."""
        if on == self.active:
            return self.active
        if not on:
            self._stop()
            return False
        if not self.available():
            return False
        from PySide6.QtMultimedia import QAudioBufferOutput, QAudioFormat
        shape = QAudioFormat()
        shape.setSampleRate(48000)
        shape.setChannelCount(2)
        shape.setSampleFormat(QAudioFormat.SampleFormat.Float)
        self.shape = shape
        self.filter = Filter(48000, 2)
        self.buffer = QAudioBufferOutput(shape)
        self.buffer.audioBufferReceived.connect(self._heard)
        self.active = True
        self.player.setAudioBufferOutput(self.buffer)
        self.output.setMuted(True)                    # le son d'origine se tait, le son traité le remplace
        return True

    def _stop(self):
        self.active = False
        self.player.setAudioBufferOutput(None)
        if self.sink is not None:
            self.sink.stop()
        self.buffer = self.sink = self.device = self.filter = None
        self.output.setMuted(False)

    def flush(self):
        """Saut dans la vidéo ou pause : ce qui attendait encore d'être joué est jeté."""
        if self.sink is not None:
            self.sink.reset()
            self.device = self.sink.start()

    def volume(self, value):
        if self.sink is not None:
            self.sink.setVolume(value)

    def _heard(self, sound):
        if not self.active or not sound.isValid():
            return
        if self.sink is None:
            from PySide6.QtMultimedia import QAudioSink
            self.sink = QAudioSink(self.shape)
            self.sink.setBufferSize(48000 * 8 // 3)   # un tiers de seconde
            self.sink.setVolume(self.output.volume())
            self.device = self.sink.start()
        samples = numpy.frombuffer(bytes(sound.constData()), numpy.float32)
        samples = samples[:len(samples) // 2 * 2].reshape(-1, 2)
        if self.device is not None:
            self.device.write(self.filter.process(samples).tobytes())
