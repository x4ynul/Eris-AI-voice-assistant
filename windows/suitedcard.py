"""The recommendation for this PC. On the first start it looks by itself, later when asked. The same as in Sources/Suited.swift."""
import settings, suited
import provider as ai
from style import Button, text
from window import SMALL, Card


class SuitedCard(Card):
    def __init__(self, app, then, is_first=False):
        """then: what shows the AI and the mode has to look again."""
        super().__init__()
        self.app, self.then, self.facts, self.is_looking = app, then, None, False
        self.button = Button("Look at what suits this PC", self.look, "Look")
        self.row("What suits this PC", self.button)
        self.about = self.note("One suggestion for the AI and the mode, from its memory, its disk and which AI is here. Nothing is installed or downloaded.")
        self.advice = text("", "font-weight: 600;", wrap=True)
        self.column.addWidget(self.advice)
        self.why = self.note("")
        self.use = Button("Use this", self._use, "Use this")
        self.column.addWidget(self.use)
        self.chosen = text("✓ Chosen", SMALL)
        self.column.addWidget(self.chosen)
        self.show_advice()
        if is_first:
            self.look()

    def look(self):
        if self.is_looking:
            return
        self.is_looking = True
        self.button.hide()
        self.about.setText("I'm looking at its memory, its disk and which AI is here.")
        suited.look_aside(self.app.post, self.found)

    def found(self, facts):
        self.facts, self.is_looking = facts, False
        try:
            self.button.change(words="Look again")
            self.button.show()
            self.about.setText(suited.words(facts))
            self.about.setMinimumHeight(self.about.heightForWidth(self.about.width()))  # the first page would cut it off otherwise
            self.show_advice()
        except RuntimeError:
            pass  # the window changed meanwhile

    def show_advice(self):
        provider, mode, why = suited.advice(self.facts) if self.facts else ("", "", "")
        is_so = provider == settings.get("provider") and mode == settings.get("mode")
        self.advice.setText(f"I suggest {'the model on this PC' if provider == 'local' else ai.title(provider)}, in {mode.capitalize()} mode." if provider else "")
        self.why.setText(why)
        for part, is_shown in ((self.advice, provider), (self.why, provider), (self.use, provider and not is_so), (self.chosen, provider and is_so)):
            part.setVisible(bool(is_shown))

    def _use(self):
        provider, mode, _ = suited.advice(self.facts)
        settings.put("provider", provider)
        settings.put("mode", mode)
        self.show_advice()
        self.then()
