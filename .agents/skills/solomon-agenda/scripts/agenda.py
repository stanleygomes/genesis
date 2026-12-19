"""Todoist day: the tasks of today as text, and the time of what was completed.

today                          prints the message of the day (only reads)
stamp [--date D] [--apply]     completed tasks without a time get the time of completion
"""

import argparse
import json
import re
import subprocess
import sys
import time
from datetime import date, datetime, timedelta

WEEKDAYS = ["segunda", "terça", "quarta", "quinta", "sexta", "sábado", "domingo"]
PRIORITY = {4: " (urgente)", 3: " (importante)"}  # the API inverts: 4 is p1
WAITS = (5, 20, None)  # seconds before trying again; None: give up


def td(*args: str) -> str:
  """Runs the Todoist CLI. Service down (5xx) or busy (429) is tried again."""
  for wait in WAITS:
    result = subprocess.run(
      ["td", *args, "--no-spinner"], capture_output=True, text=True, check=False
    )
    if result.returncode == 0:
      return result.stdout
    if wait is None or not re.search(r"HTTP (429|5\d\d)", result.stderr):
      break
    time.sleep(wait)
  raise SystemExit(f"td {args[0]} failed: {result.stderr.strip()[-300:]}")


def results(*args: str) -> list[dict]:
  return json.loads(td(*args, "--json", "--all"))["results"]


def due(task: dict) -> str:
  return (task.get("due") or {}).get("date") or ""


def local(moment: str) -> datetime:
  return datetime.fromisoformat(moment).astimezone()


def due_local(task: dict) -> str:
  """YYYY-MM-DD, plus THH:MM when the task has a time (UTC becomes local)."""
  value = due(task)
  if value.endswith("Z"):
    return local(value).strftime("%Y-%m-%dT%H:%M")
  return value[:16]


def today(_: argparse.Namespace) -> None:
  now = datetime.now()
  tasks = [(due_local(t), t) for t in results("today")]
  tasks = [pair for pair in tasks if pair[0][:10] == f"{now:%Y-%m-%d}"]
  # with a time first, in order; then the ones of the whole day, by priority
  tasks.sort(key=lambda p: (len(p[0]) == 10, p[0], -p[1]["priority"]))
  day = f"{WEEKDAYS[now.weekday()]} ({now:%d/%m})"
  if not tasks:
    print(f"Bom dia. Nada pra hoje, {day}. Dia livre.")
    return
  count = "só tem isso" if len(tasks) == 1 else f"tem {len(tasks)} coisas"
  print(f"Bom dia. Hoje, {day}, {count}:")
  for when, task in tasks:
    hour = f"{when[11:]} " if len(when) > 10 else ""
    print(f"• {hour}{task['content'].strip()}{PRIORITY.get(task['priority'], '')}")


def stamp(args: argparse.Namespace) -> None:
  """Recurring tasks stay out: changing the date would break the recurrence."""
  day = args.date
  # one day of margin on each side: the API filters in UTC
  since, until = day - timedelta(days=1), day + timedelta(days=2)
  window = ("--since", str(since), "--until", str(until))
  changed = 0
  for task in results("completed", "list", *window, "--full"):
    if not task.get("completedAt") or len(due(task)) > 10:
      continue
    at = local(task["completedAt"])
    if at.date() != day or (task.get("due") or {}).get("isRecurring"):
      continue
    if args.apply:
      td("task", "update", str(task["id"]), "--due", f"{at:%Y-%m-%d %H:%M}", "--json")
    print(f"• {task['content'].strip()} -> {at:%Y-%m-%d %H:%M}")
    changed += 1
  print(f"{day}: {changed} task(s) {'changed' if args.apply else 'to change'}")


def main() -> int:
  parser = argparse.ArgumentParser(description="Todoist day")
  commands = parser.add_subparsers(required=True)
  commands.add_parser("today", help="the message of the day").set_defaults(run=today)
  command = commands.add_parser("stamp", help="sets the time of completed tasks")
  command.add_argument(
    "--date",
    type=date.fromisoformat,
    default=date.today() - timedelta(days=1),
    help="YYYY-MM-DD (default: yesterday)",
  )
  command.add_argument("--apply", action="store_true", help="without it, only shows")
  command.set_defaults(run=stamp)
  args = parser.parse_args()
  args.run(args)
  return 0


if __name__ == "__main__":
  sys.exit(main())
