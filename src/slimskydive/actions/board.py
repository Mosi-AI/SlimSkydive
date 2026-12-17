"""2048 moves in row-major order. Only a validated spawn counts as a move."""
import re

Board = tuple[int, ...]
KEYS = {"down": 125, "left": 123, "right": 124, "up": 126}


def read_tiles(classes) -> Board | None:
    cells = [0] * 16
    for css in classes:
        if "tile" not in css:
            continue
        position = next((m for c in css if (m := re.fullmatch(r"tile-position-([1-4])-([1-4])", c))), None)
        value = next((int(c[5:]) for c in css if re.fullmatch(r"tile-[0-9]{1,6}", c)), 0)
        if not position or value < 2 or value & (value-1):
            return None
        index = int(position[1])-1 + 4*(int(position[2])-1)
        # Merges briefly expose both original tiles behind the new one.
        cells[index] = max(cells[index], value)
    return tuple(cells) if cells.count(0) <= 14 else None


def move(board: Board, direction: str) -> Board:
    result = [0] * 16
    for i in range(4):
        line = [4*i+j if direction in ("left", "right") else 4*j+i for j in range(4)]
        if direction in ("right", "down"):
            line.reverse()
        values = [board[k] for k in line if board[k]]
        for k in line:
            if not values:
                break
            v = values.pop(0)
            if values and v == values[0]:
                v += values.pop(0)
            result[k] = v
    return tuple(result)


def choose(board: Board) -> tuple[str, Board]:
    # Prefer merges, free cells and large tiles toward the bottom left.
    def score(b):
        return (b.count(0), sum(x*(4*(i//4)-i%4) for i,x in enumerate(b)))
    choices = [(d, b) for d in KEYS if (b := move(board, d)) != board]
    if not choices:
        raise RuntimeError("2048 没有合法移动，已停止")
    return max(choices, key=lambda pair: score(pair[1]))


def spawned(expected: Board, observed: Board) -> bool:
    changes = [(a,b) for a,b in zip(expected, observed, strict=True) if a != b]
    return changes in ([(0,2)], [(0,4)])
