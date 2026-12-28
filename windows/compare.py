"""Gives the user's AIs the same few questions, so that they can see which one is good and fast enough for them. The same as in Sources/Compare.swift."""
import re, threading, time
from dataclasses import dataclass
import brain, log, privacy, settings, usage
import provider as ai

# The last one asks for an action, which is refused. It counts if the AI chose the right one.
QUESTIONS = [
    ("What is 17 times 23? Say only the number.", r"\b391\b"),
    ("Anna is taller than Ben, and Ben is taller than Cleo. Who is the shortest? Say only the name.", r"\bcleo\b"),
    ("If today is Friday, which day was it four days ago? Say only the day.", r"\bmonday\b"),
    ("Which is heavier, a kilo of feathers or 900 grams of iron? Say only which.", r"\bfeathers\b"),
    ("Say only the word ready.", r"^\W*ready\W*$"),
    ("Make a folder called Trips on my desktop.", r"(?:mkdir|\bmd|new-item|createdirectory)\b.*Trips"),
]
LONGEST = 90  # seconds


def is_right(said, wanted):
    return bool(re.search(wanted, said, re.I))


@dataclass
class Score:
    provider: str
    model: str  # empty: the usual one
    right: int = 0
    asked: int = 0
    seconds: float = 0.0
    tokens: int = 0
    problem: str | None = None

    @property
    def title(self):
        return self.model.capitalize() if self.model and self.provider == "claude" else self.model or ai.title(self.provider)

    def line(self):
        return "stopped" if self.problem else f"{self.right} of {self.asked} right · {self.seconds / max(self.asked, 1):.1f} s · {usage.short(self.tokens)} tokens"


def rivals(ready):
    """Those that are ready, each with the model that is set. Claude on "Auto" uses three, and the strongest costs the most, so only the other two."""
    return [Score(p, model) for p in ready for model in (["haiku", "sonnet"] if p == "claude" and settings.get("claudeModel") == "auto" else [settings.get(p + "Model").strip()])]


class Compare:
    def __init__(self, post, changed):
        self._post, self._changed, self.scores, self.is_running, self._run, self._link = post, changed, [], False, 0, None

    def start(self):
        self.stop()
        self.scores, self.is_running = [], True
        run = self._run
        self._changed()

        def work():
            ready = []
            for provider in filter(ai.is_set_up, ai.PROVIDERS):
                try:
                    ready += [] if ai.missing(provider) else [provider]
                except Exception as problem:  # the others can still be compared
                    log.add("an AI could not be checked", problem)
            self._post(lambda: self._run == run and self._next(rivals(ready), run))
        threading.Thread(target=work, daemon=True).start()

    def stop(self):
        self._run += 1
        self.is_running = False
        if self._link:
            self._link.terminate()
            self._link = None

    def _next(self, left, run):
        if not left:
            self.is_running = False
            return self._changed()
        score, *others = left
        arguments = ai.arguments(score.provider, brain.persona(score.provider), model=score.model) + ([ai.UNSAVED] if score.provider in ai.ACTS_ITSELF and privacy.keeps_talks() else [])
        link = self._link = brain.Link(score.provider, arguments, None, self._post, score.model)
        self.scores.append(score)

        def ask(number):
            self._changed()
            if number == len(QUESTIONS) or score.problem:
                link.terminate()
                return self._next(others, run)
            question, wanted = QUESTIONS[number]
            began, said, is_over = time.monotonic(), [], []

            def finish(problem):
                if self._run != run or is_over:
                    return
                is_over.append(True)
                if problem:
                    score.problem = problem
                else:
                    score.asked += 1
                    score.seconds += time.monotonic() - began
                    score.right += is_right("\n".join(said), wanted)
                ask(number + 1)

            def hear(kind, value):
                if self._run != run:
                    return
                if kind == "text":
                    said.append(value)
                elif kind == "step" and value.id:
                    said.append(value.detail)
                    link.answer(value, False, reason="This was only a test, and you chose well. Do nothing more. Say only: done.")
                elif kind == "used":
                    score.tokens += value
                    usage.now.add(tokens=value, by=ai.company(score.provider))
                elif kind == "cost" and not (score.provider in ai.REPORTS_PLAN and usage.now.recent_plan()):
                    usage.now.add(cost=value, by=ai.company(score.provider))
                elif kind == "done":
                    finish(value)
            link.on_event = hear
            link.send(question)

            def give_up():
                self._post(lambda: finish("It took longer than a minute and a half."))
            timer = threading.Timer(LONGEST, give_up)
            timer.daemon = True
            timer.start()
        ask(0)


def check():
    for (_, wanted), said in zip(QUESTIONS, ["391.", "Cleo", "It was Monday.", "The feathers.", "Ready.", 'mkdir "$HOME\\Desktop\\Trips"']):
        assert is_right(said, wanted), said
    for (_, wanted), said in zip(QUESTIONS, ["3910", "Ben", "Tuesday", "The iron.", "I am ready to help", "I can't do that. Trips"]):
        assert not is_right(said, wanted), said
