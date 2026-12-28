"""How much of the plan is used, as Claude reports it with its answers, and what the assistant itself has used by day."""
import json, time
from dataclasses import dataclass
from datetime import date, timedelta
import files, settings


@dataclass
class PlanUse:
    name: str
    share: float  # 0 to 1
    resets: float


def plan_in(info):
    """Nothing for people who pay per use, because they have no limits."""
    windows, found = info.get("unifiedWindows") or {}, []
    for key, name in [("five_hour", "5 hours"), ("seven_day", "Week")]:
        window = windows.get(key) or {}
        if isinstance(window.get("utilization"), (int, float)) and isinstance(window.get("resetsAt"), (int, float)):
            found.append(PlanUse(name, min(max(window["utilization"], 0), 1), window["resetsAt"]))
    return found


class Usage:
    def __init__(self, file=None):
        self.ais = {}  # {"2026-01-30": {"claude": [requests, tokens, dollars or None]}}
        self._file, self.days, self.plan, self.time = file, {}, [], 0.0  # days: {"2026-01-30": [requests, tokens]}
        try:
            saved = json.loads(file.read_text("utf-8")) if file else {}
            self.days = {str(day): [int(total[0]), int(total[1])] for day, total in saved.get("days", {}).items()}
            self.ais = {str(day): {str(name): [int(a), int(b), None if c is None else float(c)] for name, (a, b, c) in all.items()} for day, all in saved.get("ais", {}).items()}
            self.plan, self.time = [PlanUse(str(use["name"]), float(use["share"]), float(use["resets"])) for use in saved.get("plan", [])], float(saved.get("time", 0))
        except (OSError, ValueError, TypeError, AttributeError, LookupError):
            pass

    def add(self, requests=0, tokens=0, cost=None, by="claude"):
        one = self.ais.setdefault(date.today().isoformat(), {}).setdefault(by, [0, 0, None])
        one[0] += requests
        one[1] += tokens
        one[2] = one[2] if cost is None else (one[2] or 0) + cost
        total = self.days.setdefault(date.today().isoformat(), [0, 0])
        total[0] += requests
        total[1] += tokens
        first = (date.today() - timedelta(6)).isoformat()  # a week is all that is shown
        self.days = {day: total for day, total in self.days.items() if day >= first}
        self.ais = {day: all for day, all in self.ais.items() if day >= first}
        self._save()

    def set_plan(self, new):
        """A report can leave out a limit. The last word on that one stays until it resets."""
        if new:
            names = {use.name for use in new}
            self.plan = sorted(new + [old for old in self.plan if old.resets > time.time() and old.name not in names], key=lambda use: use.name)
            self.time = time.time()
            self._save()

    def recent_plan(self):
        """After a day without a report the numbers say nothing any more."""
        return self.plan if time.time() - self.time < 86400 else []

    def total(self, days):
        first = (date.today() - timedelta(days - 1)).isoformat()
        return tuple(sum(total[i] for day, total in self.days.items() if day >= first) for i in (0, 1))

    def by_ai(self, days=7):
        """[(company, [requests, tokens, dollars or None])], the most used first."""
        first, sums = (date.today() - timedelta(days - 1)).isoformat(), {}
        for day, all in self.ais.items():
            for name, (requests, tokens, cost) in all.items() if day >= first else ():
                one = sums.setdefault(name, [0, 0, None])
                one[0], one[1], one[2] = one[0] + requests, one[1] + tokens, one[2] if cost is None else (one[2] or 0) + cost
        return sorted(sums.items(), key=lambda pair: (-pair[1][0], pair[0]))

    def cost(self, days):
        costs = [one[2] for _, one in self.by_ai(days) if one[2] is not None]
        return sum(costs) if costs else None

    def _save(self):
        if self._file:
            files.write(self._file, json.dumps({"days": self.days, "ais": self.ais, "plan": [vars(use) for use in self.plan], "time": self.time}))


now = Usage(settings.folder / "usage.json")


def short(count):
    """12345 gives "12K"."""
    for size, letter in [(1_000_000, "M"), (1000, "K")]:
        if count >= size:
            return f"{count / size:.1f}".removesuffix(".0") + letter if count < 10 * size else f"{count // size}{letter}"
    return str(count)


def dollars(cost):
    return "" if cost is None else " · under $0.01" if 0 < cost < 0.01 else f" · ${cost:.2f}"


def check():
    info = {"unifiedWindows": {"five_hour": {"utilization": 0.39, "resetsAt": 5}, "seven_day": {"utilization": 1.2, "resetsAt": 6}}}
    assert plan_in(info) == [PlanUse("5 hours", 0.39, 5), PlanUse("Week", 1, 6)] and plan_in({"status": "allowed"}) == []
    usage = Usage()
    usage.days = {"2020-01-01": [9, 9]}
    usage.add(requests=1)
    usage.add(tokens=8)
    assert len(usage.days) == 1 and usage.total(1) == (1, 8) == usage.total(7)
    usage.add(cost=0.5, by="custom x")
    assert usage.by_ai() == [("claude", [1, 8, None]), ("custom x", [0, 0, 0.5])] and usage.cost(1) == 0.5 and dollars(0.004) == " · under $0.01" and dollars(None) == ""
    later = time.time() + 9999
    usage.set_plan([PlanUse("5 hours", 0.2, later), PlanUse("Week", 0.5, later)])
    usage.set_plan([PlanUse("5 hours", 0.3, later)])
    assert [use.share for use in usage.recent_plan()] == [0.3, 0.5] and [short(n) for n in (999, 1500, 12345, 2_000_000)] == ["999", "1.5K", "12K", "2M"]
