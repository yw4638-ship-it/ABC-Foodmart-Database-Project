"""
APAN 5310 Final Project - ABC Foodmart
Read-only runner for the 12 final analytical procedures.

Place this file beside analytical_procedures.sql, then run:

    python run_analytics.py

The runner executes every Procedure section independently and exports one CSV
per procedure plus analytics_output_summary.csv. It never writes to the ABC
Foodmart database.
"""

from __future__ import annotations

import csv
import getpass
import re
from pathlib import Path

import psycopg2


DB_CONFIG = {
    "host": "127.0.0.1",
    "port": 5432,
    "dbname": "abc_foodmart_final",
    "user": "postgres",
    "gssencmode": "disable",
}

BASE_DIR = Path(__file__).resolve().parent
SQL_FILE = BASE_DIR / "analytical_procedures.sql"
OUTPUT_DIR = BASE_DIR / "outputs"


PROCEDURE_MARKER = re.compile(
    r"/\*\s*=+\s*\n"
    r"\s*Procedure\s+(\d+)\s*-\s*([^\n]+)\n"
    r".*?\*/",
    re.DOTALL,
)


def safe_filename(value: str) -> str:
    cleaned = re.sub(r"[^a-z0-9]+", "_", value.lower()).strip("_")
    return cleaned[:80]


def load_procedures(sql_path: Path) -> list[tuple[int, str, str]]:
    if not sql_path.exists():
        raise FileNotFoundError(
            f"SQL file not found beside the runner: {sql_path.name}"
        )

    text = sql_path.read_text(encoding="utf-8")
    matches = list(PROCEDURE_MARKER.finditer(text))
    procedures = []

    for index, match in enumerate(matches):
        number = int(match.group(1))
        title = " ".join(match.group(2).strip().split())
        start = match.end()
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        query = text[start:end].strip()
        if query.endswith(";"):
            query = query[:-1].rstrip()
        procedures.append((number, title, query))

    numbers = [number for number, _, _ in procedures]
    if numbers != list(range(1, 13)):
        raise RuntimeError(
            f"Expected Procedure markers 1 through 12; found {numbers}."
        )

    return procedures


def write_result_csv(path: Path, columns: list[str], rows: list[tuple]) -> None:
    with path.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(columns)
        writer.writerows(rows)


def main() -> None:
    procedures = load_procedures(SQL_FILE)
    OUTPUT_DIR.mkdir(exist_ok=True)

    config = DB_CONFIG.copy()
    config["password"] = getpass.getpass("PostgreSQL password: ")

    summary = []
    conn = psycopg2.connect(**config)
    try:
        conn.set_session(readonly=True, autocommit=True)
        with conn.cursor() as cur:
            cur.execute("SET search_path TO abc_foodmart;")

            print(f"Analytical procedures found: {len(procedures)}")
            print(f"Output folder: {OUTPUT_DIR}")

            for number, title, query in procedures:
                print(f"\nRunning Procedure {number}: {title}")
                cur.execute(query)
                columns = [item.name for item in cur.description]
                rows = cur.fetchall()

                output_name = (
                    f"procedure_{number:02d}_{safe_filename(title)}.csv"
                )
                output_path = OUTPUT_DIR / output_name
                write_result_csv(output_path, columns, rows)

                summary.append(
                    {
                        "procedure_number": number,
                        "procedure_title": title,
                        "result_row_count": len(rows),
                        "output_file": output_name,
                        "execution_status": "SUCCESS",
                    }
                )
                print(f"  rows exported: {len(rows):,}")
                print(f"  file: {output_name}")

        summary_path = OUTPUT_DIR / "analytics_output_summary.csv"
        with summary_path.open("w", encoding="utf-8-sig", newline="") as handle:
            writer = csv.DictWriter(
                handle,
                fieldnames=[
                    "procedure_number",
                    "procedure_title",
                    "result_row_count",
                    "output_file",
                    "execution_status",
                ],
            )
            writer.writeheader()
            writer.writerows(summary)

        print("\nAll 12 analytical procedures completed successfully.")
        print(f"Summary file: {summary_path}")
        print("Database mode: READ ONLY (no database rows were modified).")
    except Exception:
        print("\nAnalytics execution stopped at the first error.")
        print("The database was opened in READ ONLY mode and was not modified.")
        raise
    finally:
        conn.close()


if __name__ == "__main__":
    main()
