"""
APAN 5310 Final Project - ABC Foodmart
Integrated HR Operations ETL

Purpose
-------
Transform Meixuan's modeled HR operational CSV files and load the five
operational HR tables in the shared PostgreSQL schema:

    employee_shifts, attendance, time_off_requests, payroll, database_access

Important modeling notes
------------------------
1. The IBM HR source and the generated schedules are modeled/stress-test data;
   they are not actual ABC Foodmart employee records.
2. Source employee IDs (IBM EmployeeNumber) are not assumed to equal the
   identity employee_id values in PostgreSQL. They are reconciled through the
   generated employee master file using email and full-name checks.
3. Queens schedules retain their August 2026 dates. Brooklyn schedules are
   rebased to each new store's opening month so no shift predates store opening.
4. The project snapshot date is fixed at 2026-08-14 for reproducibility.
   Attendance is loaded only for shifts completed by that date; later shifts
   remain SCHEDULED.

Run this file only after the schema, stores, departments, positions, employees,
and store_managers have been loaded and validated.
"""

from __future__ import annotations

import csv
import getpass
from collections import Counter, defaultdict
from datetime import date, datetime, time, timedelta
from pathlib import Path
from typing import Any

import psycopg2
from psycopg2.extras import execute_values


SCHEMA = "abc_foodmart"
PROJECT_AS_OF_DATE = date(2026, 8, 14)
SOURCE_MONTH_START = date(2026, 8, 1)
RESET_TARGET_TABLES = True
BATCH_SIZE = 2_000


DB_CONFIG = {
    "host": "127.0.0.1",
    "port": 5432,
    "dbname": "abc_foodmart_final",
    "user": "postgres",
    "gssencmode": "disable",
}


BASE_DIR = Path(__file__).resolve().parent


def first_existing_file(*names: str) -> Path:
    """Return the first matching source file from a supported data folder."""
    search_folders = [
        BASE_DIR,
        BASE_DIR / "data",
        BASE_DIR.parent / "data",
        BASE_DIR.parent / "upload",
    ]
    for folder in search_folders:
        for name in names:
            candidate = folder / name
            if candidate.exists():
                return candidate
    raise FileNotFoundError(
        "None of these required files was found beside the ETL script: "
        + ", ".join(names)
    )


EMPLOYEES_CSV = first_existing_file("employees.csv", "employees(1).csv")
SCHEDULES_CSV = first_existing_file("schedules.csv", "schedules(1).csv")
ATTENDANCE_CSV = first_existing_file("attendance.csv", "attendance(1).csv")
TIMEOFF_CSV = first_existing_file("timeoff.csv", "timeoff(1).csv")


def normalize_text(value: str | None) -> str:
    return " ".join((value or "").strip().lower().split())


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        return list(csv.DictReader(handle))


def parse_iso_date(value: str) -> date:
    return datetime.strptime(value.strip(), "%Y-%m-%d").date()


def parse_shift_timestamp(work_date: date, value: str) -> datetime:
    """Parse HH:MM, treating 24:00 as midnight on the following day."""
    cleaned = value.strip()
    if cleaned == "24:00":
        return datetime.combine(work_date + timedelta(days=1), time.min)
    return datetime.combine(work_date, datetime.strptime(cleaned, "%H:%M").time())


def get_connection():
    config = DB_CONFIG.copy()
    config["password"] = getpass.getpass("PostgreSQL password: ")
    return psycopg2.connect(**config)


def validate_prerequisites(conn) -> None:
    required_tables = [
        "stores",
        "departments",
        "positions",
        "employees",
        "store_managers",
    ]
    counts: dict[str, int] = {}
    with conn.cursor() as cur:
        cur.execute(f"SET search_path TO {SCHEMA};")
        for table_name in required_tables:
            cur.execute(f"SELECT COUNT(*) FROM {table_name};")
            counts[table_name] = cur.fetchone()[0]

    print("Prerequisite counts:")
    for table_name, row_count in counts.items():
        print(f"  {table_name}: {row_count:,}")

    empty = [name for name, count in counts.items() if count == 0]
    if empty:
        raise RuntimeError("Required prerequisite tables are empty: " + ", ".join(empty))


def fetch_final_employee_master(conn) -> list[dict[str, Any]]:
    with conn.cursor() as cur:
        cur.execute(
            f"""
            SELECT
                e.employee_id,
                e.store_id,
                e.manager_id,
                e.first_name,
                e.last_name,
                e.email,
                e.hire_date,
                e.termination_date,
                e.employment_status,
                s.opened_date,
                s.borough,
                p.position_name,
                p.minimum_hourly_rate,
                p.maximum_hourly_rate
            FROM {SCHEMA}.employees AS e
            JOIN {SCHEMA}.stores AS s
              ON s.store_id = e.store_id
            JOIN {SCHEMA}.positions AS p
              ON p.position_id = e.position_id
            ORDER BY e.employee_id;
            """
        )
        columns = [item.name for item in cur.description]
        return [dict(zip(columns, row)) for row in cur.fetchall()]


def build_source_to_final_employee_map(
    source_employee_rows: list[dict[str, str]],
    final_employee_rows: list[dict[str, Any]],
) -> dict[int, dict[str, Any]]:
    """Reconcile IBM source IDs to the database-generated employee IDs."""
    source_email_counts = Counter(
        normalize_text(row["email"]) for row in source_employee_rows
    )

    final_by_email: dict[str, dict[str, Any]] = {
        normalize_text(row["email"]): row for row in final_employee_rows
    }
    final_by_name: dict[tuple[str, str], list[dict[str, Any]]] = defaultdict(list)
    for row in final_employee_rows:
        key = (normalize_text(row["first_name"]), normalize_text(row["last_name"]))
        final_by_name[key].append(row)

    result: dict[int, dict[str, Any]] = {}
    used_final_ids: set[int] = set()
    unresolved: list[int] = []

    for source in source_employee_rows:
        source_id = int(source["employee_id"])
        source_email = normalize_text(source["email"])
        name_key = (
            normalize_text(source["first_name"]),
            normalize_text(source["last_name"]),
        )

        match = None

        # Email is the strongest key only when it was unique in the source.
        if source_email_counts[source_email] == 1:
            match = final_by_email.get(source_email)

        # Seven source emails were duplicated. Full name resolves those rows
        # after the final employee load made every email unique.
        if match is None:
            available = [
                row for row in final_by_name.get(name_key, [])
                if row["employee_id"] not in used_final_ids
            ]
            if len(available) == 1:
                match = available[0]

        if match is None or match["employee_id"] in used_final_ids:
            unresolved.append(source_id)
            continue

        result[source_id] = match
        used_final_ids.add(match["employee_id"])

    if unresolved:
        preview = ", ".join(map(str, unresolved[:20]))
        raise RuntimeError(
            f"Could not uniquely reconcile {len(unresolved)} source employees. "
            f"First unresolved source IDs: {preview}"
        )

    if len(result) != len(source_employee_rows):
        raise RuntimeError("Employee reconciliation did not produce a one-to-one map.")

    print(
        "Employee reconciliation: "
        f"{len(result):,} source employees mapped one-to-one to PostgreSQL employees"
    )
    return result


def rebase_work_date(source_date: date, employee: dict[str, Any]) -> date:
    """Keep Queens dates and move Brooklyn dates to the store opening month."""
    store_opened = employee["opened_date"]
    if store_opened > SOURCE_MONTH_START:
        target_date = store_opened + (source_date - SOURCE_MONTH_START)
    else:
        target_date = source_date

    # No employee may work before their own hire date.
    return max(target_date, employee["hire_date"], store_opened)


def transform_shifts(
    schedule_rows: list[dict[str, str]],
    attendance_rows: list[dict[str, str]],
    employee_map: dict[int, dict[str, Any]],
) -> tuple[list[tuple], dict[int, dict[str, Any]], dict[int, str]]:
    attendance_status_by_schedule = {
        int(row["schedule_id"]): normalize_text(row["status"]).upper()
        for row in attendance_rows
    }

    shift_records: list[tuple] = []
    shift_context: dict[int, dict[str, Any]] = {}
    excluded = Counter()

    for row in schedule_rows:
        source_shift_id = int(row["schedule_id"])
        source_employee_id = int(row["employee_id"])
        employee = employee_map.get(source_employee_id)

        if employee is None:
            excluded["unmapped employee"] += 1
            continue
        if employee["employment_status"] != "ACTIVE":
            excluded["non-active employee"] += 1
            continue

        source_date = parse_iso_date(row["work_date"])
        work_date = rebase_work_date(source_date, employee)

        termination_date = employee["termination_date"]
        if termination_date is not None and work_date > termination_date:
            excluded["after termination"] += 1
            continue

        scheduled_start = parse_shift_timestamp(work_date, row["start_time"])
        scheduled_end = parse_shift_timestamp(work_date, row["end_time"])
        if scheduled_end <= scheduled_start:
            raise RuntimeError(f"Invalid transformed shift duration: {source_shift_id}")

        raw_attendance_status = attendance_status_by_schedule.get(
            source_shift_id, "PRESENT"
        )
        if work_date <= PROJECT_AS_OF_DATE:
            shift_status = (
                "NO_SHOW" if raw_attendance_status == "ABSENT" else "COMPLETED"
            )
        else:
            shift_status = "SCHEDULED"

        shift_records.append(
            (
                source_shift_id,
                employee["employee_id"],
                employee["store_id"],
                scheduled_start,
                scheduled_end,
                shift_status,
            )
        )
        shift_context[source_shift_id] = {
            "scheduled_start": scheduled_start,
            "scheduled_end": scheduled_end,
            "shift_status": shift_status,
        }

    print(f"Shifts prepared: {len(shift_records):,}")
    for reason, count in excluded.items():
        print(f"  excluded - {reason}: {count:,}")

    return shift_records, shift_context, attendance_status_by_schedule


def transform_attendance(
    attendance_rows: list[dict[str, str]],
    shift_context: dict[int, dict[str, Any]],
) -> list[tuple]:
    status_map = {
        "PRESENT": "PRESENT",
        "LATE": "LATE",
        "ABSENT": "ABSENT",
    }
    result: list[tuple] = []

    for row in attendance_rows:
        source_shift_id = int(row["schedule_id"])
        context = shift_context.get(source_shift_id)
        if context is None:
            continue

        # Future scheduled work has no actual attendance yet.
        if context["scheduled_start"].date() > PROJECT_AS_OF_DATE:
            continue

        raw_status = normalize_text(row["status"]).upper()
        attendance_status = status_map.get(raw_status, "EXCUSED")

        if attendance_status == "ABSENT":
            clock_in = None
            clock_out = None
            notes = "Modeled absence from HR source"
        elif attendance_status == "LATE":
            clock_in = context["scheduled_start"] + timedelta(minutes=15)
            clock_out = context["scheduled_end"]
            notes = "Modeled 15-minute late arrival"
        else:
            clock_in = context["scheduled_start"]
            clock_out = context["scheduled_end"]
            notes = None

        result.append(
            (
                source_shift_id,
                clock_in,
                clock_out,
                attendance_status,
                notes,
            )
        )

    print(f"Attendance records prepared: {len(result):,}")
    return result


def transform_time_off(
    timeoff_rows: list[dict[str, str]],
    employee_map: dict[int, dict[str, Any]],
) -> list[tuple]:
    request_type_map = {
        "vacation": "VACATION",
        "sick leave": "SICK",
        "personal leave": "PERSONAL",
    }
    request_status_map = {
        "approved": "APPROVED",
        "pending": "PENDING",
        "rejected": "REJECTED",
        "cancelled": "CANCELLED",
    }
    result: list[tuple] = []

    for row in timeoff_rows:
        employee = employee_map.get(int(row["employee_id"]))
        if employee is None or employee["employment_status"] != "ACTIVE":
            continue

        source_date = parse_iso_date(row["leave_date"])
        start_date = rebase_work_date(source_date, employee)
        request_type = request_type_map.get(
            normalize_text(row["leave_type"]), "OTHER"
        )
        request_status = request_status_map.get(
            normalize_text(row["status"]), "PENDING"
        )
        end_date = (
            start_date + timedelta(days=2)
            if request_type == "VACATION"
            else start_date
        )
        requested_at = datetime.combine(
            start_date - timedelta(days=7), time(hour=9)
        )
        approved_by = (
            employee["manager_id"] if request_status == "APPROVED" else None
        )

        result.append(
            (
                employee["employee_id"],
                request_type,
                start_date,
                end_date,
                request_status,
                requested_at,
                approved_by,
                "Transformed from modeled HR time-off source",
            )
        )

    print(f"Time-off requests prepared: {len(result):,}")
    return result


def execute_in_batches(cur, sql: str, rows: list[tuple]) -> None:
    for start in range(0, len(rows), BATCH_SIZE):
        execute_values(cur, sql, rows[start : start + BATCH_SIZE], page_size=BATCH_SIZE)


def reset_hr_operational_tables(conn) -> None:
    if not RESET_TARGET_TABLES:
        return
    with conn.cursor() as cur:
        cur.execute(
            f"""
            TRUNCATE TABLE
                {SCHEMA}.attendance,
                {SCHEMA}.time_off_requests,
                {SCHEMA}.payroll,
                {SCHEMA}.database_access,
                {SCHEMA}.employee_shifts
            RESTART IDENTITY;
            """
        )
    print("Target HR operational tables reset inside the current transaction.")


def load_shifts(conn, rows: list[tuple]) -> None:
    sql = f"""
        INSERT INTO {SCHEMA}.employee_shifts
            (shift_id, employee_id, store_id, scheduled_start,
             scheduled_end, shift_status)
        OVERRIDING SYSTEM VALUE
        VALUES %s;
    """
    with conn.cursor() as cur:
        execute_in_batches(cur, sql, rows)
        cur.execute(
            f"""
            SELECT setval(
                pg_get_serial_sequence('{SCHEMA}.employee_shifts', 'shift_id'),
                (SELECT MAX(shift_id) FROM {SCHEMA}.employee_shifts),
                TRUE
            );
            """
        )
    print(f"employee_shifts loaded: {len(rows):,}")


def load_attendance(conn, rows: list[tuple]) -> None:
    sql = f"""
        INSERT INTO {SCHEMA}.attendance
            (shift_id, clock_in, clock_out, attendance_status, notes)
        VALUES %s;
    """
    with conn.cursor() as cur:
        execute_in_batches(cur, sql, rows)
    print(f"attendance loaded: {len(rows):,}")


def load_time_off(conn, rows: list[tuple]) -> None:
    sql = f"""
        INSERT INTO {SCHEMA}.time_off_requests
            (employee_id, request_type, start_date, end_date,
             request_status, requested_at, approved_by, notes)
        VALUES %s;
    """
    with conn.cursor() as cur:
        execute_in_batches(cur, sql, rows)
    print(f"time_off_requests loaded: {len(rows):,}")


def load_payroll(conn) -> None:
    """Derive one payroll period from actual loaded attendance."""
    with conn.cursor() as cur:
        cur.execute(
            f"""
            WITH worked AS (
                SELECT
                    e.employee_id,
                    e.store_id,
                    ROUND(
                        SUM(
                            EXTRACT(EPOCH FROM (a.clock_out - a.clock_in)) / 3600.0
                        )::numeric,
                        2
                    ) AS total_hours,
                    ROUND(
                        COALESCE(
                            (p.minimum_hourly_rate + p.maximum_hourly_rate) / 2.0,
                            p.minimum_hourly_rate,
                            p.maximum_hourly_rate,
                            20.00
                        ),
                        2
                    ) AS hourly_rate
                FROM {SCHEMA}.attendance AS a
                JOIN {SCHEMA}.employee_shifts AS sh
                  ON sh.shift_id = a.shift_id
                JOIN {SCHEMA}.employees AS e
                  ON e.employee_id = sh.employee_id
                JOIN {SCHEMA}.positions AS p
                  ON p.position_id = e.position_id
                WHERE a.attendance_status IN ('PRESENT', 'LATE')
                  AND a.clock_in IS NOT NULL
                  AND a.clock_out IS NOT NULL
                  AND sh.scheduled_start::date
                      BETWEEN DATE '2026-08-01' AND DATE '2026-08-14'
                GROUP BY
                    e.employee_id,
                    e.store_id,
                    p.minimum_hourly_rate,
                    p.maximum_hourly_rate
            ), calculated AS (
                SELECT
                    employee_id,
                    store_id,
                    LEAST(total_hours, 80.00)::numeric(7,2) AS regular_hours,
                    GREATEST(total_hours - 80.00, 0)::numeric(7,2)
                        AS overtime_hours,
                    hourly_rate::numeric(10,2) AS hourly_rate
                FROM worked
            )
            INSERT INTO {SCHEMA}.payroll
                (employee_id, store_id, pay_period_start, pay_period_end,
                 regular_hours, overtime_hours, hourly_rate, gross_pay,
                 payment_date)
            SELECT
                employee_id,
                store_id,
                DATE '2026-08-01',
                DATE '2026-08-14',
                regular_hours,
                overtime_hours,
                hourly_rate,
                ROUND(
                    regular_hours * hourly_rate
                    + overtime_hours * hourly_rate * 1.5,
                    2
                ) AS gross_pay,
                DATE '2026-08-15'
            FROM calculated;
            """
        )
        row_count = cur.rowcount
    print(f"payroll loaded: {row_count:,}")


def load_database_access(
    conn,
    final_employee_rows: list[dict[str, Any]],
) -> None:
    """Create a small role-based access sample for executives and analysts."""
    active = [
        row for row in final_employee_rows
        if row["employment_status"] == "ACTIVE"
    ]
    selected: dict[int, str] = {}

    store_managers = sorted(
        [row for row in active if row["position_name"] == "Store Manager"],
        key=lambda row: (row["store_id"], row["employee_id"]),
    )
    for index, row in enumerate(store_managers):
        selected[row["employee_id"]] = "EXECUTIVE" if index == 0 else "MANAGER"

    # Two technical/business analysts per store from inventory/admin roles.
    analyst_candidates: dict[int, list[dict[str, Any]]] = defaultdict(list)
    for row in active:
        if row["position_name"] in {
            "Inventory Coordinator",
            "Administrative Coordinator",
        }:
            analyst_candidates[row["store_id"]].append(row)

    for store_id, candidates in analyst_candidates.items():
        for row in sorted(candidates, key=lambda item: item["employee_id"]):
            if row["employee_id"] not in selected:
                selected[row["employee_id"]] = "ANALYST"
            if sum(
                1
                for employee_id, level in selected.items()
                if level == "ANALYST"
                and next(
                    item["store_id"]
                    for item in active
                    if item["employee_id"] == employee_id
                ) == store_id
            ) >= 2:
                break

    # One separate administrator account.
    admin_candidate = next(
        (
            row for row in active
            if row["position_name"] == "Administrative Coordinator"
            and row["employee_id"] not in selected
        ),
        None,
    )
    if admin_candidate:
        selected[admin_candidate["employee_id"]] = "ADMIN"

    employee_by_id = {row["employee_id"]: row for row in active}
    rows = []
    for employee_id, access_level in sorted(selected.items()):
        employee = employee_by_id[employee_id]
        first = "".join(ch for ch in employee["first_name"].lower() if ch.isalnum())
        last = "".join(ch for ch in employee["last_name"].lower() if ch.isalnum())
        username = f"{first}.{last}.{employee_id}"
        rows.append(
            (
                employee_id,
                username,
                access_level,
                True,
                datetime(2026, 8, 14, 9, 0),
            )
        )

    sql = f"""
        INSERT INTO {SCHEMA}.database_access
            (employee_id, username, access_level, is_active, granted_at)
        VALUES %s;
    """
    with conn.cursor() as cur:
        execute_in_batches(cur, sql, rows)
    print(f"database_access loaded: {len(rows):,}")


def validate_loaded_hr_operations(conn) -> None:
    checks = {
        "shift_employee_orphans": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.employee_shifts sh
            LEFT JOIN {SCHEMA}.employees e ON e.employee_id = sh.employee_id
            WHERE e.employee_id IS NULL
        """,
        "shift_store_mismatches": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.employee_shifts sh
            JOIN {SCHEMA}.employees e ON e.employee_id = sh.employee_id
            WHERE sh.store_id <> e.store_id
        """,
        "shifts_before_hire_or_opening": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.employee_shifts sh
            JOIN {SCHEMA}.employees e ON e.employee_id = sh.employee_id
            JOIN {SCHEMA}.stores s ON s.store_id = sh.store_id
            WHERE sh.scheduled_start::date < e.hire_date
               OR sh.scheduled_start::date < s.opened_date
        """,
        "shifts_after_termination": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.employee_shifts sh
            JOIN {SCHEMA}.employees e ON e.employee_id = sh.employee_id
            WHERE e.termination_date IS NOT NULL
              AND sh.scheduled_start::date > e.termination_date
        """,
        "future_attendance": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.attendance a
            JOIN {SCHEMA}.employee_shifts sh ON sh.shift_id = a.shift_id
            WHERE sh.scheduled_start::date > DATE '2026-08-14'
        """,
        "attendance_shift_status_mismatches": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.attendance a
            JOIN {SCHEMA}.employee_shifts sh ON sh.shift_id = a.shift_id
            WHERE (a.attendance_status = 'ABSENT' AND sh.shift_status <> 'NO_SHOW')
               OR (a.attendance_status IN ('PRESENT', 'LATE')
                   AND sh.shift_status <> 'COMPLETED')
        """,
        "invalid_time_off_dates": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.time_off_requests
            WHERE end_date < start_date
        """,
        "payroll_formula_mismatches": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.payroll
            WHERE ABS(
                gross_pay
                - (regular_hours * hourly_rate
                   + overtime_hours * hourly_rate * 1.5)
            ) > 0.01
        """,
    }

    table_names = [
        "employee_shifts",
        "attendance",
        "time_off_requests",
        "payroll",
        "database_access",
    ]

    failures: dict[str, int] = {}
    print("\nFinal HR operational table counts:")
    with conn.cursor() as cur:
        for table_name in table_names:
            cur.execute(f"SELECT COUNT(*) FROM {SCHEMA}.{table_name};")
            print(f"  {table_name}: {cur.fetchone()[0]:,}")

        print("\nIntegrity checks (all must be zero):")
        for check_name, sql in checks.items():
            cur.execute(sql)
            count = cur.fetchone()[0]
            print(f"  {check_name}: {count}")
            if count != 0:
                failures[check_name] = count

    if failures:
        raise RuntimeError(f"HR operational validation failed: {failures}")
    print("HR operational validation PASSED.")


def main() -> None:
    print("Source files:")
    print(f"  {EMPLOYEES_CSV.name}")
    print(f"  {SCHEDULES_CSV.name}")
    print(f"  {ATTENDANCE_CSV.name}")
    print(f"  {TIMEOFF_CSV.name}")

    source_employees = read_csv(EMPLOYEES_CSV)
    source_schedules = read_csv(SCHEDULES_CSV)
    source_attendance = read_csv(ATTENDANCE_CSV)
    source_timeoff = read_csv(TIMEOFF_CSV)

    print("\nSource row counts:")
    print(f"  employees: {len(source_employees):,}")
    print(f"  schedules: {len(source_schedules):,}")
    print(f"  attendance: {len(source_attendance):,}")
    print(f"  timeoff: {len(source_timeoff):,}")

    conn = get_connection()
    try:
        validate_prerequisites(conn)
        final_employees = fetch_final_employee_master(conn)
        employee_map = build_source_to_final_employee_map(
            source_employees, final_employees
        )

        shifts, shift_context, _ = transform_shifts(
            source_schedules,
            source_attendance,
            employee_map,
        )
        attendance = transform_attendance(source_attendance, shift_context)
        time_off = transform_time_off(source_timeoff, employee_map)

        reset_hr_operational_tables(conn)
        load_shifts(conn, shifts)
        load_attendance(conn, attendance)
        load_time_off(conn, time_off)
        load_payroll(conn)
        load_database_access(conn, final_employees)
        validate_loaded_hr_operations(conn)

        conn.commit()
        print("\nCOMMIT complete. Integrated HR operational ETL succeeded.")
    except Exception:
        conn.rollback()
        print("\nROLLBACK complete. No partial HR operational changes were kept.")
        raise
    finally:
        conn.close()


if __name__ == "__main__":
    main()
