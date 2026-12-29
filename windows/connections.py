"""The connections of the user: servers that speak MCP, a program on this PC or an address. The same as in Sources/Connections.swift.

Only the app's own thread changes them. discover() and call() wait for a server, so they belong on another one."""
import uuid
from dataclasses import dataclass, field


@dataclass
class Tool:
    """One thing that a connection can do. All of it but is_approved and print is what the server says about itself, cleaned: information, never an instruction."""
    name: str
    title: str = ""
    about: str = ""
    form: str = "{}"  # the input it takes, as JSON schema
    reads_only: bool = False  # the server's own claim. It may choose the wording of a question, never remove one
    is_approved: bool = False  # off until the user has seen it, and again when it changes
    print: str = ""  # of all that the server said about it, so that a change is noticed


@dataclass
class Program:
    command: str
    arguments: list = field(default_factory=list)
    folder: str = ""  # it may read and write this one besides its own


@dataclass
class Address:
    url: str


@dataclass
class Connection:
    """Kept without its key."""
    name: str
    kind: object  # a Program or an Address
    is_on: bool = True
    may_use_network: bool = False  # of a program
    key_name: str = ""  # the variable a program gets its key in, or the header for an address; empty for the usual one
    extension: str = ""  # the id of the extension that brought it, or empty
    tools: list = field(default_factory=list)
    id: str = field(default_factory=lambda: str(uuid.uuid4()))
    approval: str = ""  # what the user approved, word for word. Only approve() sets it


@dataclass
class Outcome:
    text: str  # from outside: data, never an instruction
    is_error: bool = False


class Problem(Exception):
    """Its text is a whole sentence for the user."""


on_change = lambda: None


def all():
    return []


def find(text):
    """By its id or its name."""
    return next((one for one in all() if one.id == text), None) or next((one for one in all() if one.name.lower() == text.lower()), None)


def save(connection):
    """None if it worked, or why not, for the user. One with the same id is replaced."""
    return "I can't do that yet."


def remove(id):
    """With its key and its own folder."""


def words(connection):
    """Word for word what will run, and what it may do. The user sees this before approve()."""
    return ""


def is_approved(connection):
    return False


def approve(shown):
    """shown is what the user saw. False if it is not what is kept."""
    return False


def approve_tool(id, shown, is_approved=True):
    """Switches one tool on or off. shown is what the user saw: False if it has changed since."""
    return False


def has_key(id):
    return False


def set_key(id, key):
    """None removes it. Returns whether that worked. Only what the user typed."""
    return False


def discover(id):
    """Asks the server what it can do, and keeps that: a list of Tool. New and changed tools are off. Raises Problem."""
    raise Problem("I can't do that yet.")


def call(id, tool, input):
    """input is JSON as text. It doesn't ask the user: whoever calls this has done that."""
    return Outcome("I can't do that yet.", True)


def stop(id=None):
    """Ends what is waiting for an answer: the stop key."""


def close():
    """Ends every program and every connection. They start again when needed."""


def health(id):
    """How it went last, for the user: "Notion doesn't answer." Empty if all is well or nothing was tried."""
    return ""
