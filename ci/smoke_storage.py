"""Check the real server's console commands and SQLite data in a disposable smoke-test directory."""

import sqlite3
import sys
import time
from contextlib import closing
from pathlib import Path


def seed(folder):
    folder.mkdir()
    (folder / "config.yml").write_text("server:\n  name: UpgradeCheck\nstorage:\n  type: local\n")
    with closing(sqlite3.connect(folder / "reports.db")) as db:
        db.execute("""CREATE TABLE reports (
            id INTEGER PRIMARY KEY AUTOINCREMENT, reporter TEXT NOT NULL, reported TEXT NOT NULL,
            reason TEXT NOT NULL, timestamp INTEGER NOT NULL, status TEXT NOT NULL,
            resolved_by TEXT, resolved_at INTEGER, action TEXT, resolution_reason TEXT,
            moderator_note TEXT, moderator_note_by TEXT)""")
        db.execute("""INSERT INTO reports (reporter, reported, reason, timestamp, status, moderator_note, moderator_note_by)
            VALUES ('Reporter', 'SmokeTarget', 'Spam', ?, 'PENDING', 'BeforeUpgrade', 'Moderator')""",
                   (int(time.time() * 1000),))
        db.commit()


def verify(path, upgraded):
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=1)) as db:
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise RuntimeError(f"Failed integrity check for {path.name}")
        db.execute("SELECT id FROM report_cases LIMIT 1")
        if upgraded:
            rows = db.execute("""SELECT n.note FROM report_notes n JOIN reports r ON r.case_id = n.case_id
                JOIN report_cases c ON r.case_id = c.id WHERE c.status = 'PENDING'
                AND r.reporter = 'Reporter' AND c.reported_name = 'SmokeTarget' ORDER BY n.id""").fetchall()
            if rows != [("BeforeUpgrade",), ("AfterUpgrade",)]:
                raise RuntimeError(f"Unexpected notes after upgrade on {path.name}: {rows}")


def wait_for(check):
    deadline = time.monotonic() + 20
    while True:
        try:
            check()
            return
        except (RuntimeError, sqlite3.Error, StopIteration):
            if time.monotonic() >= deadline:
                raise
            time.sleep(0.25)


def check_server(folder, upgraded):
    # stdout is redirected to the server's console by the launcher.
    if upgraded:
        if "UpgradeCheck" not in (folder / "config.yml").read_text():
            raise RuntimeError("The previous server configuration was lost")
        print("cloverreports note SmokeTarget AfterUpgrade", flush=True)
    wait_for(lambda: verify(folder / "reports.db", upgraded))
    print("cloverreports backup", flush=True)
    wait_for(lambda: verify(next((folder / "backups").glob("reports-*.db")), upgraded))
    print(f"SQLite integrity and console backup verified (upgrade={upgraded})", file=sys.stderr)


if __name__ == "__main__":
    action, server, version = sys.argv[1:]
    data = Path(server).resolve() / "plugins" / "CloverReports"
    if action == "seed":
        if version == "26.4":
            seed(data)
    elif action == "check":
        check_server(data, version == "26.4")
    else:
        raise ValueError(action)
