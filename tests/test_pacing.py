import random

from faxel.core import account
from faxel.core.pacing import comfort, spoken


def test_fast_dialogue_never_drifts():
    cues = [(i * 0.6, i * 0.6 + 0.5, f"Réplique {i}") for i in range(200)]
    assert [c[0] for c in comfort(cues)] == [round(c[0], 3) for c in cues]


def test_short_answer_stays_apart():
    out = comfort([(1, 2, "Tu viens ?"), (2.5, 3, "Oui.")])
    assert [c[2] for c in out] == ["Tu viens\u202f?", "Oui."] and out[1][0] == 2.5


def test_two_speakers_keep_their_lines_and_overlaps_stay():
    out = comfort([(1, 4, "- Tu viens ?\n- Oui."), (2, 3, "♪ Musique ♪")])
    assert out[0][2].count("\n") == 1 and out[0][1] == 4


def test_long_line_is_split_in_time():
    text = "Il était une fois un homme très patient, qui attendait chaque matin le même autobus, sans jamais savoir où il allait vraiment."
    out = comfort([(10, 18, text)])
    assert len(out) == 2 and out[0][0] == 10 and out[-1][1] >= 18 and all(len(line) <= 42 for c in out for line in c[2].split("\n"))


def test_reading_time_flicker_and_repeats():
    out = comfort([(0, 0.4, "Attendez-moi tous ici, je reviens."), (5, 6, "A"), (6.1, 7, "B"), (9, 9.5, "C"), (9.6, 10, "C")])
    assert out[0][1] > 2.4 and out[1][1] == 6.06 and out[-1][:2][0] == 9 and len(out) == 4


def test_random_files_stay_ordered():
    rng = random.Random(4)
    for _ in range(200):
        at, cues = 0.0, []
        for _ in range(40):
            at += rng.random() * 3
            cues.append((at, at + rng.random() * 6, " ".join("mot" * rng.randint(1, 3) for _ in range(rng.randint(1, 40)))))
        out = comfort(cues)
        assert all(a[0] <= b[0] for a, b in zip(out, out[1:])) and all(c[1] > c[0] for c in out)
        assert {round(c[0], 3) for c in cues} <= {c[0] for c in out}


def test_daily_totals_hide_paths_and_short_plays():
    now = 1_800_000_000
    events = [dict(path="/secret/a.mp3", title="Himra  - Yorobo", video=False, start=now - 100, seconds=200),
              dict(path="/secret/a.mp3", title="Himra - Yorobo", video=False, start=now - 5000, seconds=100),
              dict(path="x", title="Trop court", video=True, start=now, seconds=5),
              dict(path="x", title="https://exemple.com/x", video=True, start=now, seconds=500),
              dict(path="x", title="Ancien", video=True, start=now - 40 * 86400, seconds=500), dict(title="abîmé")]
    found = account.daily(events, now)
    assert sum(i["seconds"] for i in found) == 300 and sum(i["plays"] for i in found) == 2
    assert "secret" not in str(found) and {i["title"] for i in found} == {"Himra - Yorobo"}


def test_spoken_word_moves_forward_then_stops():
    text = "Bonjour, je suis\nlà."
    seen = [spoken(text, 10, 14, 10 + k / 10) for k in range(40)]
    assert text[slice(*seen[0])] == "Bonjour," and seen[-1] is None and spoken(text, 10, 14, 9) is None
    moves = [s for s in seen if s]
    assert moves == sorted(moves) and len(set(moves)) == 4
