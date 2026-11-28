"""Blox Fruits sea events and what to do about them (port of Sources/SeaEvents.swift)."""

STOP, STEER_AWAY, DRIVE_PAST, HOLD_STILL = "Stop here", "Steer away", "Drive past", "Hold still"
ACTIONS = [STOP, STEER_AWAY, DRIVE_PAST, HOLD_STILL]
ACTION_HELP = {
    STOP: "Stop the boat and sound the alarm (a target).",
    STEER_AWAY: "Turn round and leave it behind, then carry on.",
    DRIVE_PAST: "Keep sailing; rocks/ships in the way are still dodged.",
    HOLD_STILL: "Let go of every key and wait (e.g. Terrorshark: you can't outrun it).",
}

BANNER_ONLY = {"prehistoric", "kitsune", "mirage", "frozen", "treasure", "shipwreck", "rumbling", "roughsea"}


class SeaEvent:
    def __init__(self, id, name, keywords, default, verified, note, exclude=()):
        self.id, self.name, self.keywords, self.default = id, name, keywords, default
        self.verified, self.note, self.exclude = verified, note, list(exclude)

    @property
    def banner_only(self):
        return self.id in BANNER_ONLY


ALL = [
    SeaEvent("prehistoric", "Prehistoric Island", ["prehistoric", "historicisland"], STOP, True, 'Banner "<Prehistoric Island>".'),
    SeaEvent("kitsune", "Kitsune Island", ["kitsuneisland", "kitsune"], DRIVE_PAST, False, "Island; full-moon / Blue Moon only."),
    SeaEvent("mirage", "Mirage Island", ["mirageisland", "mirage"], DRIVE_PAST, False, "Island used for Race Awakening."),
    SeaEvent("frozen", "Frozen Dimension", ["frozendimension", "frozen"], DRIVE_PAST, False, "Where the Leviathan is fought."),
    SeaEvent("leviathan", "Leviathan", ["leviathan"], DRIVE_PAST, False, "Boss of the Frozen Dimension."),
    SeaEvent("treasure", "Treasure Island", ["treasureisland"], DRIVE_PAST, False, "Small island event."),
    SeaEvent("shipwreck", "Haunted Shipwreck", ["shipwreck"], DRIVE_PAST, False, "Wreck event."),
    SeaEvent("terrorshark", "Terrorshark", ["terrorshark"], HOLD_STILL, True, 'Boss bar "Terrorshark [Lv. 2000] [Raid Boss]". Teleports back to you.'),
    SeaEvent("seabeast", "Sea Beast", ["seabeast"], DRIVE_PAST, True, 'Banner "<Sea Beast>". Giant creature; it can follow and hit the boat.'),
    SeaEvent("rumbling", "Rumbling Waters", ["rumblingwaters", "rumbling"], DRIVE_PAST, True, 'Banner "<Rumbling Waters>".'),
    SeaEvent("roughsea", "Rough Sea", ["roughsea"], DRIVE_PAST, True, 'Banner "<Rough Sea>".'),
    SeaEvent("shipraid", "Ship Raid", ["grandbrigade", "brigade", "shipraid"], DRIVE_PAST, False,
             "Brigades firing cannons. Driving straight away makes them despawn.", exclude=["haunted", "ghost"]),
    SeaEvent("hauntedraid", "Haunted Ship Raid", ["ghostship", "hauntedship"], DRIVE_PAST, False, "Ghost ships.", exclude=["shipwreck"]),
    SeaEvent("shark", "Shark", ["shark"], DRIVE_PAST, False, "Small sharks around the boat.", exclude=["terrorshark", "sharkman", "sharkrace"]),
    SeaEvent("piranha", "Piranha", ["piranha"], DRIVE_PAST, False, "Small piranhas around the boat."),
]


def fuzzy_contains(hay, needle):
    """Approximate substring match: up to 1 wrong letter per 6 (OCR mistakes like 'Levlathan')."""
    if needle in hay:
        return True
    max_err = max(1, len(needle) // 6)
    if len(hay) < len(needle) - max_err:
        return False
    prev = [0] * (len(hay) + 1)
    for i in range(1, len(needle) + 1):
        cur = [i] * (len(hay) + 1)
        for j in range(1, len(hay) + 1):
            cost = 0 if needle[i - 1] == hay[j - 1] else 1
            cur[j] = min(prev[j - 1] + cost, prev[j] + 1, cur[j - 1] + 1)
        prev = cur
    return min(prev) <= max_err


def match(lines, from_banner=True):
    found = []
    for line in lines:
        letters = "".join(ch for ch in line.lower() if ch.isalpha())
        if len(letters) < 4:
            continue
        for ev in ALL:
            if ev in found or (ev.banner_only and not from_banner):
                continue
            if any(x in letters for x in ev.exclude):
                continue
            if any(fuzzy_contains(letters, k) if len(k) >= 8 else k in letters for k in ev.keywords):
                found.append(ev)
    return found
