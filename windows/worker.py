"""Carries out skills, one step after the other or a few at the same time. The same as in Sources/Worker.swift.

Before a step does something, that is written down. So after a crash or a restart it is known what is done, what never began, and
what may or may not have happened: only that is asked about, and nothing is done twice."""
import errno, fnmatch, json, ntpath, os, re, shutil, threading, time, uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime
from pathlib import Path
import activity, box, codex, diary, forge, guard, log, memory, permissions, quick, skill, wakeword
from brain import AWAY, Job

NOT_WRITTEN = "I couldn't write down what I'm doing"


@dataclass
class Mark:
    state: str = "waiting"  # or "running", "done", "skipped", "failed"
    tries: int = 0
    items: list | None = None  # of a step that is done for each of several things
    at: int = 0
    did: list = field(default_factory=list)  # which of them, without those left out
    output: str = ""
    moved: list = field(default_factory=list)  # [from, to]
    is_untouched: bool = False  # it runs, but has only looked things up so far


class Run:
    def __init__(self, one, values, reason, depth=0):
        self.id, self.skill, self.values, self.reason, self.depth, self.started = uuid.uuid4().hex, one, values, reason, depth, time.time()
        self.marks = [Mark() for _ in one.steps]
        self.job = Job(one.name, False)
        self.job.group = self.id
        self.is_approved = True  # False for a plan that the user agreed to, but whose steps cover nothing
        self.parent, self.place = None, 0  # the run that uses this one, and its step
        self.is_over = self.is_undoing = self.has_spoken = self.is_resumed = False
        self.job.is_by_itself = reason in [skill.capital(starts.words) for starts in (one.schedule, one.event) if starts]  # and not started by the user a moment ago
        self.working = {}  # step: the try that counts; an answer to another one is late
        self.process, self.child = {}, {}
        self.actions = 0
        self.is_clearing = self.is_waiting = False
        self.done = None

    @property
    def is_by_itself(self):
        return self.job.is_by_itself

    _KEPT = ("id", "values", "reason", "depth", "started", "is_approved", "parent", "place", "is_undoing")

    @property
    def body(self):
        return json.dumps({"skill": self.skill.body, "marks": [asdict(mark) for mark in self.marks], **{key: getattr(self, key) for key in self._KEPT}})

    @classmethod
    def load(cls, body):
        """None if it can't be read."""
        try:
            kept = json.loads(body)
            run = cls(skill.read(kept["skill"], is_kept=True), {}, "")
            run.marks = [Mark(**mark) for mark in kept["marks"]]
            for key in cls._KEPT:
                setattr(run, key, kept[key])
        except (ValueError, KeyError, TypeError, skill.Problem) as problem:
            log.add("a skill in progress could not be read", problem)
            return None
        run.job.group, run.is_resumed, run.job.is_by_itself = run.id, True, True  # the same group after a restart
        return run if len(run.marks) == len(run.skill.steps) else None


class Worker:
    def __init__(self, brain, timers, later):
        self._brain, self._timers = brain, timers
        self._later = later  # does something on the main thread, after some seconds
        self.runs = []
        self.say = lambda text, run: None  # what the app does with news
        self.finished = lambda run, problem: None
        self.on_end = lambda run, was_stopped: None  # also of one that belongs to another
        self.set_silent = lambda on: None
        self.is_quitting = False  # then what is ended now was only interrupted

    # Starting

    def start(self, one, values=None, reason="", is_approved=True, parent=None, place=0, done=None):
        """None if it began, or why not."""
        values, depth = values or {}, parent.depth + 1 if parent else 0
        if depth >= skill.DEEPEST:
            return "Too many skills use each other."
        if len(self.runs) >= 10:
            return "Ten skills are at work already. Let one finish first."
        if missing := next((given for given in one.inputs if given.name not in values and given.value is None), None):
            return f"I don't know the {missing.name} for it."
        run = Run(one, {**{given.name: given.value for given in one.inputs if given.value is not None}, **values}, reason, depth)
        run.is_approved, run.parent, run.place, run.done = is_approved, parent and parent.id, place, done
        if parent:
            run.job.in_private, run.job.is_by_itself = parent.job.in_private, parent.is_by_itself
        if not self._save(run):
            return "I couldn't write down what I'm doing, so I left it."
        self._begin(run, parent and parent.job)
        self._next(run)
        return None

    def _begin(self, run, parent):
        self.runs.append(run)
        run.job.on_cancel = lambda: self._cancelled(run)
        self._brain.add(run.job, parent)

    def resume(self, now=None):
        """What was going on when the app ended."""
        left, unsure_of = list(filter(None, map(Run.load, forge.runs()))), {}
        for run in [run for run in left if run.is_undoing]:
            left.remove(run)
            forge.drop_run(run.id)
            self.say(f"I was stopped while taking back “{run.skill.name}”. Please have a look whether everything is as it was.", run)
        for run in left:  # all of them before the first one goes on, because it could be over at once
            if run.parent and not any(other.id == run.parent for other in left):
                run.parent = None
            children, unsure = {other.place: other for other in left if other.parent == run.id}, unsure_of.setdefault(run.id, [])
            for i, mark in enumerate(run.marks):
                if mark.state != "running":
                    continue
                if i not in children and self._is_harmless(run, i):
                    mark.state = "waiting"
                    continue
                run.working[i] = object()  # busy until it is known
                if i in children:
                    children[i].done = self._answer(run, i)
                else:
                    unsure.append(i)
        for run in sorted(left, key=lambda run: -run.depth):  # what is used by another one first
            unsure = unsure_of[run.id]
            self._begin(run, None)
            if (now or time.time()) - run.started > 24 * 3600:
                self._allow(run, f"go on with “{run.skill.name}”", f"It began on {datetime.fromtimestamp(run.started):%d %B at %H:%M}, and I was stopped in between.", 1,
                          lambda is_allowed, run=run, unsure=unsure: self._settle(run, unsure) if is_allowed else self._finish(run, "you didn't want to go on"))
            else:
                self._settle(run, unsure)

    def _settle(self, run, unsure):
        """Nobody knows whether these happened, so the user says."""
        for i in unsure:
            def answered(is_allowed, i=i):
                if run.is_over:
                    return
                run.working.pop(i, None)
                if not is_allowed:
                    return self._finish(run, f"you didn't want me to do step {i + 1} again")
                run.marks[i].state = "waiting"
                self._go_on(run, lambda: self._next(run))
            self._allow(run, f"do this step of “{run.skill.name}” again", f"I was stopped in the middle of it, so it may have happened already: {self._words(run, i)}", 2, answered)
        self._next(run)

    @staticmethod
    def _is_harmless(run, i):
        """Doing it once more changes nothing."""
        step = run.skill.steps[i]
        if step.act == "do":
            return all(kind in ("volume", "mute", "open", "workspace", "centre", "time", "date", "time left", "summary", "due") for kind, *_ in quick.commands_in(step.text) or [])
        return step.act in ("say", "ask", "wait") or step.act == "ai" and run.marks[i].is_untouched

    # Going on

    @staticmethod
    def _save(run):
        return run.job.in_private or forge.keep_run(run.id, run.body)

    def _go_on(self, run, then):
        """Whoever can't write it down doesn't do it."""
        then() if self._save(run) else self._finish(run, NOT_WRITTEN)

    def _next(self, run):
        if run.is_over or run.is_undoing:
            return
        steps, marks = run.skill.steps, run.marks
        is_done = lambda i: marks[i].state in ("done", "skipped") or marks[i].state == "failed" and steps[i].otherwise == "go on"
        if all(map(is_done, range(len(marks)))):
            return self._finish(run, None)
        done = {steps[i].id for i in range(len(steps)) if is_done(i)}
        ready = [i for i in range(len(steps)) if marks[i].state == "waiting" and i not in run.working
                 and (all(map(is_done, range(i))) if steps[i].needs is None else set(steps[i].needs) <= done)]
        for i in sorted(ready, key=lambda i: (-steps[i].priority, i)):
            if run.is_over or len(run.working) >= 3:
                return
            if i in run.working or marks[i].state != "waiting":
                continue  # an earlier one in this loop was over at once, and began it
            if steps[i].act == "ai" and self._brain.is_full:  # the user's own requests come first
                if not run.is_waiting:  # one look for all of them
                    run.is_waiting = True

                    def again():
                        run.is_waiting = False
                        self._next(run)
                    self._later(5, again)
                continue
            run.working[i] = object()
            self._act(run, i)

    def _value(self, name, run, i):
        steps, mark = run.skill.steps, run.marks[i]
        if name == "item":
            return mark.items[mark.at] if mark.items and mark.at < len(mark.items) else None
        if name == "last":
            before = range(i) if steps[i].needs is None else [k for k, step in enumerate(steps) if step.id and step.id in steps[i].needs]
            return next((run.marks[k].output for k in reversed(before) if run.marks[k].state == "done" and run.marks[k].output), "")
        if name == "today":
            return f"{datetime.now():%Y-%m-%d}"
        if name == "time":
            return quick.clock(datetime.now())
        return run.values[name] if name in run.values else next((run.marks[k].output for k, step in enumerate(steps) if step.id == name), None)

    def _act(self, run, i):
        if run.is_over:
            return
        step, mark = run.skill.steps[i], run.marks[i]
        fill = lambda text: skill.fill(text, lambda name: self._value(name, run, i))
        if step.each and mark.items is None:
            mark.items = items(fill(step.each), is_listed=not step.each.startswith("{{"))
            if len(mark.items) > skill.MOST_ITEMS:
                return self._failed(run, i, f"that is for {len(mark.items)} things, and I stop at {skill.MOST_ITEMS}")
        if mark.items is not None and mark.at >= len(mark.items):
            return self._complete(run, i, "done" if mark.items else "skipped")
        if step.only and not step.only.holds(fill):
            if mark.items is None:
                return self._complete(run, i, "skipped")
            mark.at += 1
            return self._go_on(run, lambda: self._later(0, lambda: self._act(run, i)))
        run.actions += 1
        if run.actions > skill.MOST_ACTIONS:
            return self._finish(run, f"it did more than {skill.MOST_ACTIONS} things")
        run.working[i] = object()
        self._perform(step, run, i, fill, self._answer(run, i))

    def _answer(self, run, i):
        """What is called once this try is over. It only counts once, and not if it comes after another try has begun."""
        mine = run.working.get(i)

        def answered(works, output):
            def go_on():
                if mine is not None and run.working.get(i) is mine:
                    run.working[i] = object()
                    self._over(run, i, works, output)
            self._later(0, go_on)
        return answered

    def _over(self, run, i, works, output):
        if run.is_over or self.is_quitting:
            return
        run.process.pop(i, None)
        run.child.pop(i, None)
        step, mark = run.skill.steps[i], run.marks[i]
        output = reason = output[:30_000].strip()
        if works and step.check and not step.check.holds(lambda text: skill.fill(text, lambda name: output if name == "last" else self._value(name, run, i))):
            works, reason = False, f"it didn't turn out as it should: {step.check.words}"
        if works:
            mark.output, mark.tries = (output if mark.items is None else f"{mark.output}\n{output}".strip()), 0
            if mark.items is not None:
                mark.did.append(mark.at)
                mark.at += 1
            if mark.items is None or mark.at >= len(mark.items):
                return self._complete(run, i, "done")
            mark.state = "waiting"
            return self._go_on(run, lambda: self._act(run, i))
        if not works and reason == AWAY:  # it may take days until the user is back
            return self._allow(run, f"try step {i + 1} of “{run.skill.name}” again", f"It needed your OK while you were away, so I stopped there. Part of it may be done already: {self._words(run, i)}", 2,
                             lambda is_allowed: self._act(run, i) if is_allowed else self._failed(run, i, reason))
        if mark.tries < step.retries and not re.search(r"(^|: )you (didn't|said no)", reason):  # a no is a no
            mark.tries += 1
            mark.state, now = "waiting", run.working[i]
            return self._go_on(run, lambda: self._later(3 ** mark.tries, lambda: run.working.get(i) is now and self._act(run, i)))
        self._failed(run, i, reason)

    @staticmethod
    def _words(run, i):
        mark = run.marks[i]
        return run.skill.steps[i].words + (f"\nNow for: {mark.items[mark.at]}" if mark.items and mark.at < len(mark.items) else "")

    def _failed(self, run, i, reason):
        run.working.pop(i, None)
        run.marks[i].state = "failed"
        step, short = run.skill.steps[i], (reason.strip().splitlines() or ["no reason given"])[-1][:200]
        activity.add(f"Skill: {run.skill.name}", f"Step {i + 1} didn't work", reason, is_private=run.job.in_private, group=run.job.group)
        if step.otherwise == "go on":
            return self._go_on(run, lambda: self._next(run))
        problem = f"step {i + 1} didn't work: {short}"
        self._take_back(run, problem) if step.otherwise == "undo" else self._finish(run, problem)

    def _complete(self, run, i, state):
        run.working.pop(i, None)
        run.marks[i].state = state

        def go_on():
            output = run.marks[i].output
            if state == "done" and run.skill.steps[i].act == "ai" and output and not run.done and not self._is_used(run, i):
                run.has_spoken = True
                self.say(output, run)
            self._next(run)
        self._go_on(run, go_on)

    @staticmethod
    def _is_used(run, i):
        """Whether a later step does something with the answer. Otherwise it is for the user."""
        id = run.skill.steps[i].id
        for j, step in enumerate(run.skill.steps[i + 1:], i + 1):
            used = {*step.placeholders, *skill.placeholders(step.each), *(name for one in (step.only, step.check) if one for name in skill.placeholders(one.first + one.second))}
            if id and id in used or "last" in used and (j == i + 1 if step.needs is None else id in step.needs):
                return True
        return False

    # Ending

    def _end(self, run, was_stopped=False):
        run.is_over = True
        self._clear(run)
        if run in self.runs:
            self.runs.remove(run)
        if not run.job.in_private:
            forge.drop_run(run.id)
        self.on_end(run, was_stopped)

    def _finish(self, run, problem):
        if run.is_over:
            return
        self._end(run)
        self._brain.remove(run.job)
        activity.add(f"Skill: {run.skill.name}", f"Stopped: {problem}" if problem else "Finished", run.reason, is_held=bool(problem), is_private=run.job.in_private, group=run.job.group)
        if run.done:
            return run.done(not problem, problem or next((mark.output for mark in reversed(run.marks) if mark.output), ""))
        self.finished(run, problem)

    def _cancelled(self, run):
        """The user stopped it, or it belongs to one that was stopped."""
        if run.is_over or self.is_quitting:
            run.is_over = True
            for process in run.process.values():  # or it would go on without anyone watching
                codex.end(process)
            return
        self._end(run, was_stopped=True)
        activity.add(f"Skill: {run.skill.name}", "Stopped by you", run.reason, is_held=True, is_private=run.job.in_private, group=run.job.group)
        if run.done:
            run.done(False, "it was stopped")

    def _clear(self, run):
        processes, children = [*run.process.values()], [*run.child.values(), *(other.job for other in self.runs if other.parent == run.id)]
        run.process, run.child, run.working = {}, {}, {}
        for process in processes:
            threading.Thread(target=codex.end, args=(process,), daemon=True).start()
        for job in children:
            if job in self._brain.background:
                self._brain.cancel(job)
        run.is_clearing = True  # nobody said no to what is taken off the screen now
        self._brain.decline(run.job)
        run.is_clearing = False

    def _take_back(self, run, problem):
        """Takes the finished steps back, the last one first."""
        run.is_undoing = True
        self._clear(run)
        if not self._save(run):
            return self._finish(run, problem)
        left = []
        for i in reversed(range(len(run.marks))):
            step, mark = run.skill.steps[i], run.marks[i]
            times = reversed(mark.did) if mark.items is not None else [None] if mark.state == "done" else []
            left += [(step, i, moved, None) for moved in reversed(mark.moved)] + [(undo, i, None, at) for at in times for undo in step.undo]
        failed, is_any = 0, bool(left)
        stays = [str(i + 1) for i, step in enumerate(run.skill.steps) if run.marks[i].state == "done" and step.act in ("do", "run", "ai", "use") and not step.undo]

        def one():
            if run.is_over:
                return
            if not left:
                back = "" if not is_any else f". I couldn't take back {failed} of the things done before" if failed else ". I took back what I could" if stays else ". I took back what was done before"
                return self._finish(run, problem + back + (f". What step{'s' if len(stays) > 1 else ''} {', '.join(stays)} did stays as it is" if stays else ""))
            step, i, moved, at = left.pop(0)
            if at is not None:
                run.marks[i].at = at

            def then(works, output):
                nonlocal failed
                failed += not works
                self._later(0, one)
            if moved:
                return self._aside(lambda: (put_back(moved, step.act == "copy"), ""), then)
            self._perform(step, run, i, lambda text: skill.fill(text, lambda name: self._value(name, run, i)), then)
        one()

    # Doing a step

    def _aside(self, work, then):
        """Something slow, off the main thread."""
        def run():
            try:
                result = work()
            except Exception as problem:  # the skill is waiting for an answer
                log.add("a step of a skill failed", problem)
                result = False, "something went wrong"
            self._later(0, lambda: then(*result))
        threading.Thread(target=run, daemon=True).start()

    def _perform(self, step, run, i, fill, then):
        name, mark = f"Skill: {run.skill.name}", run.marks[i]
        is_filled = bool(step.placeholders)

        def begin(work):
            """Written down first."""
            if run.is_over:
                return
            if not run.is_undoing:
                mark.state, mark.is_untouched = "running", step.act == "ai"
            self._go_on(run, work)
        getattr(self, f"_{step.act}")(step, run, i, fill, then, begin, name, is_filled)

    def _say(self, step, run, i, fill, then, begin, name, is_filled):
        text = fill(step.text)

        def work():
            run.has_spoken = True
            self.say(text, run)
            then(True, "")
        begin(work)

    def _wait(self, step, run, i, fill, then, begin, name, is_filled):
        begin(lambda: self._later(int(step.text), lambda: then(True, "")))

    def _ask(self, step, run, i, fill, then, begin, name, is_filled):
        self._allow(run, f"go on with “{run.skill.name}”", fill(step.text), 1, lambda is_allowed: then(True, "") if is_allowed else self._finish(run, "you said no"))

    def _do(self, step, run, i, fill, then, begin, name, is_filled):
        text = fill(step.text)
        if (on := wakeword.wants_silence(text)) is not None:
            return begin(lambda: (self.set_silent(on), then(True, "")))
        commands = quick.commands_in(text)
        if not commands:
            return then(False, f"“{text}” isn't an everyday command")

        def work():
            activity.add(name, "Did it without the AI", text, is_private=run.job.in_private, group=run.job.group)
            said = ""
            for command in commands:
                outcome = quick.run(command, self._timers)
                if outcome and outcome[1]:
                    said = outcome[0]
                elif not outcome and command[0] not in ("play", "pause"):  # it already plays, or is quiet
                    return then(False, f"“{text}” can't be done right now")
            if said and not self._is_used(run, i):
                run.has_spoken = True
                self.say(said, run)
            then(True, said)
        begin(work)

    def _run(self, step, run, i, fill, then, begin, name, is_filled):
        command = skill.fill(step.text, lambda name: self._value(name, run, i), is_command=True)
        action = guard.Step("1", "PowerShell", {"command": command}, timeout=(step.timeout or 120) * 1000)
        if excluded := guard.excluded(action, guard.frontmost()):
            return then(False, f"{excluded} is on your list of excluded apps")
        if diary.is_meant(command) or memory.is_meant(command):
            return then(False, "only the AI can look that up")
        concern = forge.verdict(command, is_filled)
        is_boxed, level = forge.is_boxed(command, concern, is_filled), forge.level(command, concern)

        def go(note):
            def work():
                activity.add(name, activity.title(action) + note, command, level=2 if is_boxed else level, is_private=run.job.in_private, group=run.job.group)
                held = run.process

                def started(process):
                    held[i] = process
                    if run.is_over or run.process is not held:  # stopped while it was starting
                        codex.end(process)

                def act():
                    output, works = codex.act(action, box.wrap(command) if is_boxed else None, started)
                    return works, "" if output == "(No output)" else output
                self._aside(act, then)
            begin(work)
        if not concern or is_boxed:
            return go(" in the box" if is_boxed else "")
        if run.is_approved and (forge.covers(command, concern, is_filled) or permissions.allows(permissions.Grant("command", command), is_forgotten=True)):
            return go(", as you approved")
        self._allow(run, concern, command, level, lambda is_allowed: go(", which you allowed") if is_allowed else then(False, "you didn't allow it"))

    def _move(self, step, run, i, fill, then, begin, name, is_filled):
        source, folder, is_copy = fill(step.text), fill(step.to), step.act == "copy"
        if not source.strip():
            return then(False, f"there is no file to {step.act}")

        def go():
            def over(moved, problem):
                if moved:
                    run.marks[i].moved.append(moved)
                activity.add(name, "Copied a file" if is_copy else "Moved a file", " → ".join(moved) if moved else source, level=2, is_private=run.job.in_private, group=run.job.group,
                             taking_back=activity.Undo({}, moved=(*moved, is_copy)) if moved else None)
                then(not problem, problem or moved[1])
            begin(lambda: self._aside(lambda: put(source, folder, is_copy), over))
        if run.is_approved and forge.covers_files(step):
            return go()
        self._allow(run, f"{step.act} a file", f"{source} → {folder}", 2, lambda is_allowed: go() if is_allowed else then(False, "you didn't allow it"))
    _copy = _move

    def _use(self, step, run, i, fill, then, begin, name, is_filled):
        wanted = fill(step.text)
        other = forge.named(wanted)
        if not other:
            return then(False, f"there is no skill called “{wanted}”")
        if not other.is_ready:
            return then(False, f"the skill “{other.skill.name}” isn't approved or is switched off")
        # “file” in particular is only for what really landed: moving that needs no question.
        if unknown := next((key for key in sorted(step.values) if key not in {given.name for given in other.skill.inputs}), None):
            return then(False, f"the skill “{other.skill.name}” has no “{unknown}” to fill in")

        def work():
            values = {key: fill(value) for key, value in step.values.items()}
            if problem := self.start(other.skill, values, f"Used by “{run.skill.name}”", parent=run, place=i, done=then):
                then(False, problem)
        begin(work)

    def _ai(self, step, run, i, fill, then, begin, name, is_filled):
        prompt, limit = fill(step.text), step.timeout or 1800

        def work():
            job = self._brain.work(prompt, run.job, is_filled, lambda answer, problem: then(not problem, problem or answer))

            def acts():
                if run.marks[i].is_untouched:
                    run.marks[i].is_untouched = False
                    self._save(run)
            job.on_act = acts
            if job not in self._brain.background:
                return  # it could not begin
            run.child[i] = job

            def late():
                if run.child.get(i) is job:
                    then(False, f"the AI took longer than {quick.spoken(limit)}")
                    del run.child[i]
                    self._brain.cancel(job)
            self._later(limit, late)
        begin(work)

    def _allow(self, run, concern, detail, level, then):
        """Waits as long as it takes: the user may be away. Nothing goes on without them."""
        def answered(is_allowed, span):
            if run.is_over or run.is_clearing or self.is_quitting:
                return
            activity.add(f"Skill: {run.skill.name}", f"{'You allowed' if is_allowed else 'Held back'}: {concern}", detail, is_held=not is_allowed, level=level, is_private=run.job.in_private, group=run.job.group)
            then(is_allowed)
        self._brain.ask_user(guard.Approval(run.job, concern, detail, answered, level))


def rehearsal(one):
    """What would happen right now, without doing any of it."""
    known = {"today": f"{datetime.now():%Y-%m-%d}", **{given.name: given.value or "…" for given in one.inputs}}
    fill, lines = lambda text: skill.fill(text, lambda name: known.get(name, "…")), []
    for i, step in enumerate(one.steps, 1):
        notes = []
        if step.only and "{{" not in step.only.first + step.only.second:
            notes.append("that is so right now" if step.only.holds(fill) else "not now, so this is left out")
        if step.each and "{{" not in step.each:
            found = items(step.each)
            notes.append(f"{len(found)} right now: {', '.join(re.split(r'[\\/]', name)[-1] for name in found[:3])}{' …' if len(found) > 3 else ''}" if found else "nothing fits right now")
        if need := forge.need(step, one):
            notes.append(need)
        lines.append(f"{i}. {step.words}" + (f"\n    {'; '.join(notes)}" if notes else ""))
    return "\n".join(lines)


def items(text, is_listed=True):
    """The files of a pattern such as "~/Downloads/*.png", or the lines of a list."""
    text = text.strip()
    if is_listed and re.match(r"~|/|[A-Za-z]:[\\/]", text) and "\n" not in text:
        folder, pattern = (text, "*") if not re.search(r"[*?]", re.split(r"[\\/]", text)[-1]) else re.fullmatch(r"(.*)[\\/]([^\\/]*)", text).groups()  # a folder means what is in it
        folder = skill.where(folder)
        return [os.path.join(folder, name) for name in files_in(folder) if fnmatch.fnmatchcase(name.lower(), pattern.lower().replace("[", "[[]"))]
    parts = text.splitlines() if "\n" in text or not is_listed else text.split(",")
    return [part.strip() for part in parts if part.strip()]


def files_in(folder):
    """The names of those the user can see."""
    try:
        with os.scandir(folder) as found:
            return sorted(one.name for one in found if not one.name.startswith((".", "~$")) and not getattr(one.stat(follow_symlinks=False), "st_file_attributes", 0) & 6)  # hidden or system, such as desktop.ini
    except OSError:
        return []


# Moving and copying for skills. The app does it itself, so nothing is ever replaced, and it can be taken back.

_FIXED = set("desktop|documents|downloads|music|pictures|videos|favorites|contacts|links|saved games|searches|3d objects|eris|public".split("|"))


def way(source, folder, is_copy=False):
    """Where it really comes from and goes to, or None if it may not. Nothing is done here."""
    written = source.replace("/", "\\")
    above, name = ntpath.split(guard.HOME + written[1:] if written.startswith("~\\") else written)
    if not re.match(r"[A-Za-z]:\\", above) or name.strip(". ") == "" or name != name.strip() or name.endswith("."):
        return None
    source, place = ntpath.join(guard.full(above), name), guard.full(folder)  # a link is moved itself
    home, up = guard.HOME.lower(), ntpath.dirname(source).lower()
    # The folders that Windows made, such as Documents, stay where they are. OneDrive may hold them.
    if up == home and (name.lower() in _FIXED or name.lower().startswith("onedrive")) or up.startswith(home + "\\onedrive") and "\\" not in up[len(home) + 1:] and name.lower() in _FIXED:
        return None
    if not is_copy and guard.is_own(place) and not guard.is_own(source):
        return None  # from there it could be deleted without a question
    return (source, place) if all(map(guard.is_ordinary, (source, guard.full(source), place))) else None


def put(source, folder, is_copy):
    """([from, to], None), or (None, why not). May take a while."""
    found = way(source, folder, is_copy)
    return place(*found, is_copy) if found else (None, "I leave settings, hidden files and private places alone, and move nothing into my own folder")


def place(source, folder, is_copy):
    if not os.path.lexists(source):
        return None, f"“{os.path.basename(source)}” isn't there any more"
    if f"{folder}{os.sep}".lower().startswith(f"{source}{os.sep}".lower()):
        return None, "a folder can't go into itself"
    try:
        os.makedirs(folder, exist_ok=True)
        stem, end = (os.path.basename(source), "") if os.path.isdir(source) else os.path.splitext(os.path.basename(source))
        for number in range(1, 1001):
            target = os.path.join(folder, stem + (f" {number}" if number > 1 else "") + end)
            if target.lower() == source.lower():
                return None, "it is there already"
            if os.path.lexists(target):
                continue
            _transfer(source, target, is_copy)
            return [source, target], None
        return None, "too many files have that name"
    except (OSError, shutil.Error) as problem:
        return None, getattr(problem, "strerror", None) or str(problem)


def _transfer(source, target, is_copy):
    if not is_copy:
        try:
            return os.rename(source, target)  # Windows never replaces anything this way
        except OSError as problem:
            if problem.errno != errno.EXDEV and getattr(problem, "winerror", 0) != 17:
                raise  # 17: to another drive, so it has to be copied
    is_folder = os.path.isdir(source) and not os.path.islink(source)
    try:
        shutil.copytree(source, target, symlinks=True) if is_folder else shutil.copy2(source, target, follow_symlinks=False)
    except BaseException:  # half of it is worse than nothing; the original is untouched
        shutil.rmtree(target, ignore_errors=True) if is_folder else Path(target).unlink(missing_ok=True)
        raise
    if not is_copy:
        shutil.rmtree(source) if is_folder else os.unlink(source)


def put_back(moved, is_copy):
    source, target = moved
    try:
        if is_copy:
            return memory.trash(Path(target))
        if os.path.lexists(source):
            return False
        _transfer(target, source, False)
        return True
    except (OSError, shutil.Error) as problem:
        log.add("a file was not moved back", problem)
        return False


def check():
    """The runner: in order, only with an OK, never twice. Runs no real command."""
    import tempfile
    from unittest import mock
    import brain as engine, privacy, settings
    from skill import Condition, Input, Skill, Step
    with (tempfile.TemporaryDirectory() as folder, mock.patch.object(settings, "folder", Path(folder)), mock.patch.object(forge, "on_change", lambda: None), mock.patch.object(activity, "is_checking", True)):
        place_, ran, waiting = Path(folder), [], []
        asked, said, ended, allows = [], [], [], True

        def act(step, command=None, started=lambda process: None):
            ran.append(command or step.input["command"])
            return ("no such thing", False) if "fail" in ran[-1] else (ran[-1].removeprefix("Write-Output "), True)

        def pump(is_done=lambda: ended, seconds=5):
            end = time.time() + seconds
            while time.time() < end and not is_done():
                due = [one for one in waiting if one[0] <= time.time()]
                for one in due:
                    waiting.remove(one)
                    one[1]()
                while (approval := brain.asking):
                    asked.append(approval.concern)
                    brain.reply(allows, approval)
                time.sleep(0.002)

        def worker():
            one = Worker(brain, quick.Timers(lambda name: None), lambda seconds, action: waiting.append((time.time() + seconds, action)))
            one.say, one.set_silent = lambda text, run: said.append(text), lambda on: said.append(f"silent {on}")
            one.finished = lambda run, problem: ended.append(problem or "fine")
            return one

        def clear():
            for one in (asked, said, ended, ran):
                one.clear()

        def run(steps, **values):
            clear()
            if problem := worker().start(Skill("Test", steps), values, "check"):
                return problem
            pump()
            assert not brain.background and not forge.runs(), "a finished skill leaves nothing behind"
            return ended[0] if ended else "it never ended"
        try:
            brain = engine.Brain(lambda work: waiting.append((0, work)))
            with mock.patch.object(codex, "act", act), mock.patch.object(guard, "excluded", lambda *_: None):
                assert run([Step("say", "a"), Step("do", "turn on silent mode"), Step("run", "Write-Output {{word}}", id="x"), Step("say", "{{x}}{{last}}")], word="b; $(c)") == "fine"
                assert said == ["a", "silent True", "'b; $(c)''b; $(c)'"] and not asked, said  # what is filled in stays text

                # Conditions, lists, trying again, checking, and going on.
                for name in ("1.txt", "2.txt", "3.md"):
                    (place_ / name).write_text(name)
                each = f"{folder}{os.sep}*.txt"
                assert run([Step("say", "{{item}}", only=Condition("contains", "{{item}}", "2.txt", True), each=each), Step("say", "no", only=Condition("exists", "/none"))]) == "fine"
                assert [os.path.basename(text) for text in said] == ["1.txt"], said
                assert run([Step("run", "Write-Output fail", otherwise="go on"), Step("say", "b")]) == "fine" and said == ["b"]
                assert run([Step("run", "Write-Output fail"), Step("say", "b")]).startswith("step 1 didn't work") and not said
                assert "didn't turn out" in run([Step("run", "Write-Output a", check=Condition("contains", "{{last}}", "b"))])
                assert "300 things" in run([Step("say", "{{item}}", each=",".join(map(str, range(300))))]) and not said
                # The most important first, and the end last.
                assert run([Step("say", "low", id="a", needs=[]), Step("say", "high", id="b", needs=[], priority=9), Step("say", "end", needs=["a", "b"])]) == "fine" and said == ["high", "low", "end"], said

                # A list is taken back one by one.
                assert run([Step("say", "{{item}}", each="x,y", undo=[Step("say", "back {{item}}")]), Step("run", "Write-Output fail", otherwise="undo")]).startswith("step 2 didn't work") and said == ["x", "y", "back y", "back x"], said

                # An OK is asked for, and no means no. Approving a skill doesn't cover what is serious.
                assert run([Step("ask", "Sure?"), Step("say", "b")]) == "fine" and len(asked) == 1
                allows = False
                assert run([Step("ask", "Sure?"), Step("say", "b")]) == "you said no" and not said
                for command in ("Remove-Item ~\\eris-check-none", "git push", "Start-Process tel:123"):
                    assert "didn't allow it" in run([Step("run", command)]) and len(asked) == 1 and not ran, command
                assert "didn't allow it" in run([Step("run", "git push", retries=3)]) and len(asked) == 1  # a no is a no
                assert "didn't allow it" in run([Step("run", "Move-Item {{a}} ~\\eris-check-none")], a="~\\eris-check-none2") and len(asked) == 1 and not ran
                allows = True

                # Only asked, never done: these are the user's real folders.
                for source, to in (("~\\.ssh\\a", "~\\Desktop"), ("~\\a.txt", "~\\AppData"), ("~\\a.txt", "~\\AppData\\x"), ("C:\\Windows\\a", "~\\x"), ("~\\Documents", "~\\x"), ("~", "~\\x"), ("~\\x\\..", "~\\y"),
                                   ("~\\a.txt", "~\\Eris"), ("~\\a.txt", "C:\\"), ("~\\OneDrive\\Documents", "~\\x"), ("~\\OneDrive", "~\\x"), ("a.txt", "~\\x"), ("~\\a.txt", str(guard.WORKSPACE) + "\\x")):
                    assert way(source, to) is None, (source, to)
                assert way("~\\Downloads\\a.txt", "~\\Documents\\x") and way("~/Downloads/a.txt", "~/Documents/x") and way("~\\a.txt", str(guard.WORKSPACE) + "\\x", is_copy=True)
                # Nothing is ever replaced, and it can go back.
                target = str(place_ / "to")
                first, _ = place(str(place_ / "1.txt"), target, True)
                second, _ = place(str(place_ / "1.txt"), target, False)
                assert [os.path.basename(one[1]) for one in (first, second)] == ["1.txt", "1 2.txt"] and not (place_ / "1.txt").exists()
                (place_ / "1.txt").write_text("new")
                assert not put_back(second, False) and (place_ / "1.txt").read_text() == "new"
                (place_ / "1.txt").unlink()
                assert put_back(second, False) and (place_ / "1.txt").read_text() == "1.txt"
                assert place(target, target + os.sep + "in", False)[1] and place(str(place_ / "none"), target, False)[1]

                # One skill uses another, but not one that isn't approved, never without an end, and it can't pretend that a file landed.
                forge.save(Skill("Inner", [Step("say", "in"), Step("run", "Write-Output out")]), "you", True)
                assert run([Step("use", "Inner"), Step("say", "{{last}}")]) == "fine" and said == ["in", "out"], said
                forge.save(Skill("Inner", [Step("say", "other")]), "ai", False)
                assert "isn't approved" in run([Step("use", "Inner")]) and not said
                forge.save(Skill("Inner", [Step("use", "Inner")]), "you", True)
                assert "Too many skills" in run([Step("use", "Inner")])
                forge.save(Skill("Inner", [Step("say", "{{a}}")], inputs=[Input("a")]), "you", True)
                assert "no “file”" in run([Step("use", "Inner", values={"a": "x", "file": "~/b"})]) and not said

                # A crash: what is done isn't done again, and what may have happened is asked about.
                def crash(steps, *states):
                    clear()
                    left = Run(Skill("Test", steps), {}, "check")
                    for mark, state in zip(left.marks, states):
                        mark.state = state
                    assert forge.keep_run(left.id, left.body)
                    worker().resume()
                    pump()
                    assert not forge.runs() and not brain.background
                steps = [Step("say", "one"), Step("run", "Write-Output two"), Step("say", "{{last}} three")]
                crash(steps, "done", "waiting")
                assert (ended, said, asked) == (["fine"], ["two three"], [])
                crash(steps, "done", "running")
                assert (ended, said, asked) == (["fine"], ["two three"], ["do this step of “Test” again"])
                allows = False
                crash(steps, "done", "running")
                assert "didn't want" in ended[0] and not said and not ran
                allows = True
                crash([Step("use", "Inner", values={"a": "x"}), Step("say", "end")], "running")  # the one it used is gone: nobody waits forever
                assert ended == ["fine"] and len(asked) == 1 and said == ["x", "end"]
                assert "What step 1 did stays" in run([Step("run", "Write-Output a"), Step("run", "Write-Output fail", otherwise="undo")])

                # Quitting in the middle keeps the paper, and stopping doesn't.
                clear()
                one = worker()
                assert one.start(Skill("Test", [Step("wait", "9"), Step("say", "end")]), reason="check") is None
                one.is_quitting = True
                brain.cancel_all()
                assert len(forge.runs()) == 1 and Run.load(forge.runs()[0]).marks[0].state == "running"
                forge.drop_run(Run.load(forge.runs()[0]).id)
                assert worker().start(Skill("Test", [Step("wait", "9")]), reason="check") is None
                brain.cancel(brain.background[0])
                assert not forge.runs() and not brain.background and not said
                # Nothing of a private session is written down.
                with mock.patch.object(privacy, "is_on", True):
                    assert worker().start(Skill("Test", [Step("wait", "9")]), reason="check") is None and not forge.runs()
                brain.end_private()
                assert not brain.background
                # If it can't be written down, it isn't done.
                with mock.patch.object(forge, "keep_run", lambda *_: False):
                    assert worker().start(Skill("Test", [Step("say", "a")]), reason="check") and not said
        finally:
            activity.end_private()
            forge.close()
