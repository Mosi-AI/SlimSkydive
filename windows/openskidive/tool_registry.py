"""The scheduler and both model transports share the same public action contract."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Tool:
    name: str
    fields: str
    group: str
    purpose: str

    def check(self, args):
        names = self.fields.split()
        if set(args) != set(names) or any(type(args[key]) is not TYPES[key] for key in names):
            raise ValueError("invalid_proposal")


WINDOW_OPS = ("close", "minimize", "maximize", "restore", "left", "right")
TYPES = dict(x=int, y=int, index=int, steps=int, key=str, name=str, direction=str,
             site=str, text=str, query=str, window_id=str, operation=str, element_id=str)
SPECS = (
    Tool("open_application", "name", "app", "Open an exact entry from apps."),
    Tool("find_app", "query", "lookup", "Look up a requested local app by short name or purpose. "
         "For a calculator try Calculator or 计算器. Wait for indexed choices."),
    Tool("launch_app", "index", "app_choice", "Choose one result of find_app."),
    Tool("list_tabs", "query", "lookup", "Find an open tab using the user's own words."),
    Tool("list_windows", "query", "lookup", "Find an open window using the user's own words."),
    Tool("switch_tab", "index", "switch", "Choose a tab from the current lookup."),
    Tool("switch_window", "index", "switch", "Choose a window from the current lookup."),
    Tool("window_control", "window_id operation", "window",
         "Use the supplied window ID and exactly the requested operation: " + ", ".join(WINDOW_OPS) + "."),
    Tool("inspect_ui", "", "desktop_lookup", "Inspect native controls in the current window without input."),
    Tool("find_element", "query", "desktop_lookup", "Find an accessible control by its short visible label."),
    Tool("invoke_element", "element_id", "element", "Invoke a matching safe button or menu item."),
    Tool("select_element", "element_id", "element", "Select an accessible list or tab item."),
    Tool("toggle_element", "element_id", "element", "Toggle a switch only when explicitly requested."),
    Tool("expand_element", "element_id", "element", "Expand a menu or tree node."),
    Tool("collapse_element", "element_id", "element", "Collapse a menu or tree node."),
    Tool("set_value", "element_id text", "element", "Set an empty field to the dictated text exactly."),
    Tool("open_site", "site", "web", "Open an exact entry from sites."),
    Tool("web_search", "query", "web", "Search verbatim words from this goal. Local context selects the engine."),
    Tool("type_text", "text", "web", "Fill only an empty focused web field with literal dictated text."),
    Tool("browser_history", "direction", "web", "One explicit back or forward step, including 后退."),
    Tool("move", "x y", "pointer", "Move to a visible point."),
    Tool("scroll", "direction steps", "pointer", "Scroll up or down by 1 to 4 steps."),
    Tool("navigate", "key", "pointer", "Use page_up, page_down, home or end."),
    Tool("click", "x y", "click", "Click one visible safe link, tab, edit or tree item."),
    Tool("click_target", "index", "click", "Select an indexed visible target."),
    Tool("select_target", "index", "selection", "Select a bound candidate."),
    Tool("arrow", "key", "game", "Play a requested game move."),
    Tool("stop", "", "finish", "Stop if uncertain or blocked."),
    Tool("done", "", "finish", "Complete only when the goal is visible."),
    Tool("clarify", "", "selection", "Decline an ambiguous selection."),
)
TOOLS = {spec.name: spec for spec in SPECS}
WEB = tuple(spec.name for spec in SPECS if spec.group == "web")
ELEMENT_TOOLS = tuple(spec.name for spec in SPECS if spec.group == "element")
DESKTOP_TOOLS = ("window_control", *ELEMENT_TOOLS)
DESKTOP_LOOKUPS = tuple(spec.name for spec in SPECS if spec.group == "desktop_lookup")


def argument_schema():
    return {key: ({"type": "STRING", "enum": list(WINDOW_OPS)} if key == "operation" else
                  {"type": "INTEGER" if TYPES[key] is int else "STRING"})
            for key in sorted({key for spec in SPECS for key in spec.fields.split()})}


def instructions(names=None):
    return "\n".join(f"{spec.name}({', '.join(spec.fields.split())}) {spec.purpose}"
                     for spec in SPECS if (spec.name in names if names is not None else
                     spec.group in {"web", "app", "lookup", "pointer", "finish"}))


def check_proposal(name, args):
    if name not in TOOLS:
        raise ValueError("invalid_proposal")
    TOOLS[name].check(args)
