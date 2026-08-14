"""
APAN 5310 Final Project - ABC Foodmart
Integrated Products, Suppliers, Purchasing, and Inventory ETL

This loader preserves the 15-category / 157-product master already used by
sales_details. It does NOT load the incompatible UCI gift/homeware catalog.

Source/model boundary
---------------------
* Supplier names and food-group coverage come from the public NYC Good Food
  Purchasing dataset.
* Supplier-product relationships, costs, purchase orders, deliveries, current
  inventory, and expiration batches are deterministic modeled records used to
  test the ABC Foodmart relational design. They are not claimed as actual
  commercial relationships or transactions.
* Historical inventory SALE movements are linked to the real transformed
  grocery baskets already stored in sales_details.

Run after the shared schema, Tong sales ETL, and HR core/operations ETL.
The script is idempotent for its target tables: it resets only the eight
supply-chain fact/dimension tables that were empty before integration.
"""

from __future__ import annotations

import csv
import getpass
import re
from collections import Counter, defaultdict
from datetime import date, datetime, time, timedelta
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from pathlib import Path
from typing import Any

import psycopg2
from psycopg2.extras import execute_values


SCHEMA = "abc_foodmart"
PROJECT_AS_OF_DATE = date(2026, 8, 14)
RESET_TARGET_TABLES = True
BATCH_SIZE = 2_000
ACTUAL_SUPPLIER_LIMIT = 12

DB_CONFIG = {
    "host": "127.0.0.1",
    "port": 5432,
    "dbname": "abc_foodmart_final",
    "user": "postgres",
    "gssencmode": "disable",
}

BASE_DIR = Path(__file__).resolve().parent


def first_existing_file(*names: str) -> Path:
    folders = [
        BASE_DIR,
        BASE_DIR / "raw_data",
        BASE_DIR / "data",
        BASE_DIR.parent / "data",
        BASE_DIR.parent / "upload",
    ]
    for folder in folders:
        for name in names:
            candidate = folder / name
            if candidate.exists():
                return candidate
    raise FileNotFoundError(
        "Required NYC purchasing source not found. Tried: " + ", ".join(names)
    )


NYC_PURCHASING_CSV = first_existing_file(
    "nyc_good_food_purchasing.csv",
    "nyc_good_food_purchasing(1).csv",
)


CATEGORY_TO_NYC_GROUPS = {
    "Produce": ["Produce"],
    "Dairy": ["Milk & Dairy"],
    "Meat & Seafood": ["Meat", "Seafood"],
    "Bakery": ["Bread, Grains & Legumes"],
    "Beverages": ["Beverages"],
    "Beer": ["Beverages"],
    "Snacks & Candy": ["Condiments & Snacks"],
    "Pantry & Dry Goods": ["Bread, Grains & Legumes", "Condiments & Snacks"],
    "Frozen Foods": ["Meals"],
}

MODELED_SUPPLIERS = [
    "ABC Modeled General Merchandise Distributor",
    "ABC Modeled Household and Personal Care Supply",
]

PERISHABLE_SHELF_LIFE_DAYS = {
    "Produce": 7,
    "Dairy": 14,
    "Meat & Seafood": 7,
    "Bakery": 5,
    "Frozen Foods": 90,
}


def normalize(value: str | None) -> str:
    return " ".join((value or "").strip().split())


def slug(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", value.lower()).strip("-")


def money(value: Decimal | float | int | str) -> Decimal:
    return Decimal(str(value)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def parse_decimal(value: str | None) -> Decimal | None:
    cleaned = re.sub(r"[^0-9.\-]", "", value or "")
    if cleaned in {"", "-", "."}:
        return None
    try:
        return Decimal(cleaned)
    except InvalidOperation:
        return None


def get_connection():
    config = DB_CONFIG.copy()
    config["password"] = getpass.getpass("PostgreSQL password: ")
    return psycopg2.connect(**config)


def read_nyc_source(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        return list(csv.DictReader(handle))


def profile_nyc_source(rows: list[dict[str, str]]) -> None:
    vendors = Counter(normalize(row.get("Vendor")) for row in rows)
    vendors.pop("", None)
    groups = Counter(normalize(row.get("Food Product Group")) for row in rows)
    groups.pop("", None)
    valid_cost_quantity = 0
    for row in rows:
        quantity = parse_decimal(row.get("# of Units"))
        cost = parse_decimal(row.get("Total Cost"))
        if quantity is not None and cost is not None and quantity > 0 and cost >= 0:
            valid_cost_quantity += 1

    print("NYC source profile:")
    print(f"  source rows: {len(rows):,}")
    print(f"  nonblank vendors: {len(vendors):,}")
    print(f"  food product groups: {len(groups):,}")
    print(f"  rows with usable quantity and cost: {valid_cost_quantity:,}")


def validate_prerequisites(conn) -> None:
    required = {
        "stores": 1,
        "categories": 1,
        "products": 1,
        "sales_transactions": 1,
        "sales_details": 1,
        "employees": 1,
        "database_access": 1,
    }
    counts = {}
    with conn.cursor() as cur:
        for table_name in required:
            cur.execute(f"SELECT COUNT(*) FROM {SCHEMA}.{table_name};")
            counts[table_name] = cur.fetchone()[0]

    print("Prerequisite counts:")
    for name, count in counts.items():
        print(f"  {name}: {count:,}")

    empty = [name for name, count in counts.items() if count == 0]
    if empty:
        raise RuntimeError("Required prerequisite tables are empty: " + ", ".join(empty))

    if counts["products"] != 157 or counts["categories"] != 15:
        raise RuntimeError(
            "Canonical product master mismatch. Expected 15 categories and "
            f"157 products, found {counts['categories']} and {counts['products']}."
        )


def fetch_master_data(conn) -> dict[str, list[dict[str, Any]]]:
    queries = {
        "stores": f"""
            SELECT store_id, store_name, borough, opened_date
            FROM {SCHEMA}.stores ORDER BY store_id
        """,
        "products": f"""
            SELECT p.product_id, p.product_name, p.unit_price, p.reorder_level,
                   c.category_id, c.category_name
            FROM {SCHEMA}.products p
            JOIN {SCHEMA}.categories c ON c.category_id = p.category_id
            WHERE p.is_active = TRUE
            ORDER BY p.product_id
        """,
        "managers": f"""
            SELECT sm.store_id, e.first_name || ' ' || e.last_name AS manager_name
            FROM {SCHEMA}.store_managers sm
            JOIN {SCHEMA}.employees e ON e.employee_id = sm.employee_id
            WHERE sm.end_date IS NULL
            ORDER BY sm.store_id, sm.start_date DESC
        """,
    }
    output: dict[str, list[dict[str, Any]]] = {}
    with conn.cursor() as cur:
        for name, sql in queries.items():
            cur.execute(sql)
            columns = [item.name for item in cur.description]
            output[name] = [dict(zip(columns, row)) for row in cur.fetchall()]
    return output


def build_supplier_evidence(
    source_rows: list[dict[str, str]],
) -> tuple[list[dict[str, Any]], dict[str, Counter]]:
    vendor_counts = Counter()
    vendor_group_counts: dict[str, Counter] = defaultdict(Counter)

    for row in source_rows:
        vendor = normalize(row.get("Vendor"))
        group = normalize(row.get("Food Product Group"))
        if not vendor:
            continue
        vendor_counts[vendor] += 1
        if group:
            vendor_group_counts[vendor][group] += 1

    selected_actual = [
        vendor for vendor, _ in vendor_counts.most_common(ACTUAL_SUPPLIER_LIMIT)
    ]
    supplier_rows = [
        {
            "supplier_name": vendor,
            "contact_name": None,
            "phone": None,
            "email": None,
            "street_address": None,
            "city": None,
            "state": None,
            "postal_code": None,
            "is_active": True,
            "source_type": "NYC_PUBLIC_VENDOR",
        }
        for vendor in selected_actual
    ]
    supplier_rows.extend(
        {
            "supplier_name": name,
            "contact_name": None,
            "phone": None,
            "email": None,
            "street_address": None,
            "city": None,
            "state": None,
            "postal_code": None,
            "is_active": True,
            "source_type": "MODELED_GAP_FILLER",
        }
        for name in MODELED_SUPPLIERS
    )

    print(
        f"Suppliers prepared: {len(supplier_rows)} "
        f"({len(selected_actual)} source-derived names, {len(MODELED_SUPPLIERS)} modeled)"
    )
    return supplier_rows, vendor_group_counts


def reset_supply_chain_tables(conn) -> None:
    if not RESET_TARGET_TABLES:
        return
    with conn.cursor() as cur:
        cur.execute(
            f"""
            TRUNCATE TABLE
                {SCHEMA}.expiration_records,
                {SCHEMA}.inventory_transactions,
                {SCHEMA}.inventory,
                {SCHEMA}.deliveries,
                {SCHEMA}.purchase_order_details,
                {SCHEMA}.purchase_orders,
                {SCHEMA}.supplier_products,
                {SCHEMA}.suppliers
            RESTART IDENTITY;
            """
        )
    print("Supply-chain target tables reset inside the current transaction.")


def load_suppliers(conn, supplier_rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    loaded = []
    with conn.cursor() as cur:
        for row in supplier_rows:
            cur.execute(
                f"""
                INSERT INTO {SCHEMA}.suppliers
                    (supplier_name, contact_name, phone, email, street_address,
                     city, state, postal_code, is_active)
                VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s)
                RETURNING supplier_id;
                """,
                (
                    row["supplier_name"], row["contact_name"], row["phone"],
                    row["email"], row["street_address"], row["city"],
                    row["state"], row["postal_code"], row["is_active"],
                ),
            )
            loaded.append({**row, "supplier_id": cur.fetchone()[0]})
    print(f"suppliers loaded: {len(loaded):,}")
    return loaded


def choose_suppliers_for_category(
    category_name: str,
    loaded_suppliers: list[dict[str, Any]],
    vendor_group_counts: dict[str, Counter],
) -> list[dict[str, Any]]:
    desired_groups = CATEGORY_TO_NYC_GROUPS.get(category_name, [])
    actual = [
        supplier for supplier in loaded_suppliers
        if supplier["source_type"] == "NYC_PUBLIC_VENDOR"
    ]
    scored = []
    for supplier in actual:
        score = sum(
            vendor_group_counts[supplier["supplier_name"]][group]
            for group in desired_groups
        )
        if score > 0:
            scored.append((score, supplier))
    scored.sort(key=lambda item: (-item[0], item[1]["supplier_name"]))

    candidates = [supplier for _, supplier in scored]
    modeled = [
        supplier for supplier in loaded_suppliers
        if supplier["source_type"] == "MODELED_GAP_FILLER"
    ]
    if len(candidates) < 2:
        candidates.extend(modeled)
    if not candidates:
        candidates = modeled
    return candidates


def update_reorder_levels(conn, products: list[dict[str, Any]]) -> None:
    rows = []
    fast_categories = {"Produce", "Dairy", "Meat & Seafood", "Bakery", "Beverages"}
    for product in products:
        base = 24 if product["category_name"] in fast_categories else 12
        reorder_level = base + (product["product_id"] % 17)
        rows.append((reorder_level, product["product_id"]))
        product["reorder_level"] = reorder_level
    with conn.cursor() as cur:
        execute_values(
            cur,
            f"""
            UPDATE {SCHEMA}.products AS p
            SET reorder_level = v.reorder_level
            FROM (VALUES %s) AS v(reorder_level, product_id)
            WHERE p.product_id = v.product_id;
            """,
            rows,
            page_size=BATCH_SIZE,
        )
    print(f"product reorder levels updated: {len(rows):,}")


def load_supplier_products(
    conn,
    products: list[dict[str, Any]],
    suppliers: list[dict[str, Any]],
    vendor_group_counts: dict[str, Counter],
) -> tuple[list[dict[str, Any]], dict[int, list[dict[str, Any]]]]:
    relationships: list[dict[str, Any]] = []
    by_supplier: dict[int, list[dict[str, Any]]] = defaultdict(list)

    for product in products:
        candidates = choose_suppliers_for_category(
            product["category_name"], suppliers, vendor_group_counts
        )
        # Deterministically rotate supplier choice so the same two vendors do
        # not receive every product in a category.
        start = product["product_id"] % len(candidates)
        chosen = []
        for offset in range(len(candidates)):
            supplier = candidates[(start + offset) % len(candidates)]
            if supplier["supplier_id"] not in {item["supplier_id"] for item in chosen}:
                chosen.append(supplier)
            if len(chosen) == 2:
                break

        if len(chosen) < 2:
            raise RuntimeError(
                f"Could not assign two suppliers to product {product['product_id']}."
            )

        for rank, supplier in enumerate(chosen):
            factor = Decimal("0.60") + Decimal(
                str(((product["product_id"] + supplier["supplier_id"]) % 13) / 100)
            )
            relationship = {
                "supplier_id": supplier["supplier_id"],
                "product_id": product["product_id"],
                "supplier_product_code": (
                    f"ABC-{supplier['supplier_id']:03d}-{product['product_id']:04d}"
                ),
                "supplier_price": money(Decimal(product["unit_price"]) * factor),
                "lead_time_days": 2 + ((product["product_id"] + supplier["supplier_id"]) % 6),
                "minimum_order_quantity": 6 * (1 + (product["product_id"] % 4)),
                "is_preferred_supplier": rank == 0,
                "category_name": product["category_name"],
            }
            relationships.append(relationship)
            by_supplier[supplier["supplier_id"]].append(relationship)

    values = [
        (
            row["supplier_id"], row["product_id"], row["supplier_product_code"],
            row["supplier_price"], row["lead_time_days"],
            row["minimum_order_quantity"], row["is_preferred_supplier"],
        )
        for row in relationships
    ]
    with conn.cursor() as cur:
        execute_values(
            cur,
            f"""
            INSERT INTO {SCHEMA}.supplier_products
                (supplier_id, product_id, supplier_product_code, supplier_price,
                 lead_time_days, minimum_order_quantity, is_preferred_supplier)
            VALUES %s;
            """,
            values,
            page_size=BATCH_SIZE,
        )
    print(f"supplier_products loaded: {len(relationships):,}")
    return relationships, by_supplier


def month_starts(start: date, count: int) -> list[date]:
    output = []
    year, month = start.year, start.month
    for _ in range(count):
        output.append(date(year, month, 1))
        month += 1
        if month == 13:
            month = 1
            year += 1
    return output


def create_purchase_plan(
    stores: list[dict[str, Any]],
    suppliers: list[dict[str, Any]],
    by_supplier: dict[int, list[dict[str, Any]]],
) -> list[dict[str, Any]]:
    eligible_suppliers = [
        supplier for supplier in suppliers
        if len(by_supplier.get(supplier["supplier_id"], [])) >= 5
    ]
    plans: list[dict[str, Any]] = []

    queens = [store for store in stores if store["borough"] == "Queens"]
    for store in queens:
        for month_index, month_start in enumerate(month_starts(date(2014, 1, 1), 24)):
            for order_slot in range(2):
                supplier = eligible_suppliers[
                    (store["store_id"] * 7 + month_index * 2 + order_slot)
                    % len(eligible_suppliers)
                ]
                products = by_supplier[supplier["supplier_id"]]
                line_count = min(10, len(products))
                start = (month_index * 5 + store["store_id"] + order_slot) % len(products)
                selected = [products[(start + i) % len(products)] for i in range(line_count)]
                order_date = month_start + timedelta(days=3 + order_slot * 13)
                average_lead = max(
                    2,
                    round(sum(row["lead_time_days"] for row in selected) / len(selected)),
                )
                expected = order_date + timedelta(days=average_lead)
                plans.append(
                    {
                        "supplier_id": supplier["supplier_id"],
                        "store_id": store["store_id"],
                        "order_date": order_date,
                        "expected_delivery_date": expected,
                        "historical": True,
                        "lines": selected,
                    }
                )

    brooklyn = [store for store in stores if store["borough"] == "Brooklyn"]
    for store in brooklyn:
        for slot in range(3):
            supplier = eligible_suppliers[
                (store["store_id"] * 5 + slot) % len(eligible_suppliers)
            ]
            products = by_supplier[supplier["supplier_id"]]
            line_count = min(12, len(products))
            start = (store["store_id"] * 11 + slot * 7) % len(products)
            selected = [products[(start + i) % len(products)] for i in range(line_count)]
            expected = store["opened_date"] - timedelta(days=3 + slot * 2)
            plans.append(
                {
                    "supplier_id": supplier["supplier_id"],
                    "store_id": store["store_id"],
                    "order_date": PROJECT_AS_OF_DATE - timedelta(days=slot),
                    "expected_delivery_date": expected,
                    "historical": False,
                    "lines": selected,
                }
            )

    print(f"Purchase orders prepared: {len(plans):,}")
    return plans


def load_orders_details_deliveries(
    conn,
    plans: list[dict[str, Any]],
    manager_by_store: dict[int, str],
) -> list[dict[str, Any]]:
    accepted_receipts: list[dict[str, Any]] = []
    order_count = detail_count = delivery_count = 0

    with conn.cursor() as cur:
        for plan_index, plan in enumerate(plans, start=1):
            initial_status = "APPROVED" if not plan["historical"] else "RECEIVED"
            if not plan["historical"] and plan["expected_delivery_date"] <= PROJECT_AS_OF_DATE + timedelta(days=21):
                initial_status = "SHIPPED"

            cur.execute(
                f"""
                INSERT INTO {SCHEMA}.purchase_orders
                    (supplier_id, store_id, order_date, expected_delivery_date,
                     order_status, created_by, notes)
                VALUES (%s,%s,%s,%s,%s,%s,%s)
                RETURNING purchase_order_id;
                """,
                (
                    plan["supplier_id"], plan["store_id"], plan["order_date"],
                    plan["expected_delivery_date"], initial_status,
                    "supply_chain_etl",
                    "Modeled ABC Foodmart order; supplier name derived from NYC public purchasing evidence.",
                ),
            )
            purchase_order_id = cur.fetchone()[0]
            order_count += 1
            partial_order = False

            for line_index, relationship in enumerate(plan["lines"], start=1):
                quantity = relationship["minimum_order_quantity"] * (
                    2 + ((plan_index + line_index) % 5)
                )
                cur.execute(
                    f"""
                    INSERT INTO {SCHEMA}.purchase_order_details
                        (purchase_order_id, product_id, quantity_ordered, unit_cost)
                    VALUES (%s,%s,%s,%s)
                    RETURNING purchase_order_detail_id;
                    """,
                    (
                        purchase_order_id, relationship["product_id"],
                        quantity, relationship["supplier_price"],
                    ),
                )
                detail_id = cur.fetchone()[0]
                detail_count += 1

                if not plan["historical"]:
                    continue

                signature = plan_index * 31 + line_index
                delay_days = [-1, 0, 0, 1, 3][signature % 5]
                delivery_date = plan["expected_delivery_date"] + timedelta(days=delay_days)

                if signature % 41 == 0:
                    delivery_status = "REJECTED"
                    delivered_quantity = max(1, quantity // 4)
                    partial_order = True
                elif signature % 17 == 0:
                    delivery_status = "PARTIALLY_ACCEPTED"
                    delivered_quantity = max(1, (quantity * 8) // 10)
                    partial_order = True
                else:
                    delivery_status = "ACCEPTED"
                    delivered_quantity = quantity

                cur.execute(
                    f"""
                    INSERT INTO {SCHEMA}.deliveries
                        (purchase_order_detail_id, delivery_date,
                         quantity_delivered, delivery_status, received_by, notes)
                    VALUES (%s,%s,%s,%s,%s,%s)
                    RETURNING delivery_id;
                    """,
                    (
                        detail_id, delivery_date, delivered_quantity,
                        delivery_status, manager_by_store.get(plan["store_id"]),
                        "Deterministic modeled receiving outcome.",
                    ),
                )
                delivery_id = cur.fetchone()[0]
                delivery_count += 1

                if delivery_status in {"ACCEPTED", "PARTIALLY_ACCEPTED"}:
                    accepted_receipts.append(
                        {
                            "delivery_id": delivery_id,
                            "store_id": plan["store_id"],
                            "product_id": relationship["product_id"],
                            "quantity": delivered_quantity,
                            "delivery_date": delivery_date,
                        }
                    )

            if plan["historical"] and partial_order:
                cur.execute(
                    f"""
                    UPDATE {SCHEMA}.purchase_orders
                    SET order_status = 'PARTIALLY_RECEIVED'
                    WHERE purchase_order_id = %s;
                    """,
                    (purchase_order_id,),
                )

    print(f"purchase_orders loaded: {order_count:,}")
    print(f"purchase_order_details loaded: {detail_count:,}")
    print(f"deliveries loaded: {delivery_count:,}")
    return accepted_receipts


def load_inventory_master(
    conn,
    stores: list[dict[str, Any]],
    products: list[dict[str, Any]],
) -> tuple[dict[tuple[int, int], int], dict[tuple[int, int], int]]:
    inventory_ids: dict[tuple[int, int], int] = {}
    targets: dict[tuple[int, int], int] = {}
    with conn.cursor() as cur:
        for store in stores:
            for product in products:
                if store["opened_date"] > PROJECT_AS_OF_DATE:
                    target_quantity = 0
                else:
                    span = max(1, product["reorder_level"] * 2)
                    target_quantity = (
                        product["product_id"] * 13 + store["store_id"] * 17
                    ) % (span + 1)
                shelf_location = (
                    f"A{product['category_id']:02d}-S{1 + product['product_id'] % 8:02d}"
                )
                cur.execute(
                    f"""
                    INSERT INTO {SCHEMA}.inventory
                        (store_id, product_id, quantity_in_stock,
                         shelf_location, last_updated)
                    VALUES (%s,%s,0,%s,%s)
                    RETURNING inventory_id;
                    """,
                    (
                        store["store_id"], product["product_id"],
                        shelf_location, datetime.combine(PROJECT_AS_OF_DATE, time(23, 59)),
                    ),
                )
                key = (store["store_id"], product["product_id"])
                inventory_ids[key] = cur.fetchone()[0]
                targets[key] = target_quantity
    print(f"inventory master rows loaded: {len(inventory_ids):,}")
    return inventory_ids, targets


def fetch_sales_movements(conn) -> list[dict[str, Any]]:
    with conn.cursor() as cur:
        cur.execute(
            f"""
            SELECT
                sd.sales_detail_id,
                st.store_id,
                sd.product_id,
                sd.quantity,
                st.transaction_time
            FROM {SCHEMA}.sales_details sd
            JOIN {SCHEMA}.sales_transactions st
              ON st.sales_transaction_id = sd.sales_transaction_id
            ORDER BY st.transaction_time, sd.sales_detail_id;
            """
        )
        columns = [item.name for item in cur.description]
        return [dict(zip(columns, row)) for row in cur.fetchall()]


def load_inventory_transactions(
    conn,
    inventory_ids: dict[tuple[int, int], int],
    targets: dict[tuple[int, int], int],
    sales_movements: list[dict[str, Any]],
    accepted_receipts: list[dict[str, Any]],
) -> int:
    total_sales: Counter = Counter()
    for row in sales_movements:
        total_sales[(row["store_id"], row["product_id"])] += int(row["quantity"])

    receipt_totals: Counter = Counter()
    for row in accepted_receipts:
        receipt_totals[(row["store_id"], row["product_id"])] += int(row["quantity"])

    transaction_rows: list[tuple] = []

    # Opening balance guarantees that reconstructed historical sales do not
    # create a negative running stock position.
    for key, sold_quantity in total_sales.items():
        inventory_id = inventory_ids[key]
        opening_quantity = sold_quantity + 100
        transaction_rows.append(
            (
                inventory_id, "ADJUSTMENT", opening_quantity,
                datetime(2013, 12, 31, 23, 59), None, None,
                "Modeled opening balance for reconstructed historical sales ledger.",
            )
        )

    for row in sales_movements:
        transaction_rows.append(
            (
                inventory_ids[(row["store_id"], row["product_id"])],
                "SALE", -int(row["quantity"]), row["transaction_time"],
                "SALES_DETAIL", row["sales_detail_id"],
                "Historical sale linked to integrated sales_details.",
            )
        )

    for row in accepted_receipts:
        transaction_rows.append(
            (
                inventory_ids[(row["store_id"], row["product_id"])],
                "PURCHASE_RECEIPT", int(row["quantity"]),
                datetime.combine(row["delivery_date"], time(hour=10)),
                "DELIVERY", row["delivery_id"],
                "Accepted quantity from modeled delivery.",
            )
        )

    # Reconcile the incomplete historical ledger to the modeled 2026 physical
    # inventory snapshot. This explicitly represents the multi-year source gap.
    for key, inventory_id in inventory_ids.items():
        current_balance = (
            (total_sales[key] + 100 if total_sales[key] else 0)
            - total_sales[key]
            + receipt_totals[key]
        )
        adjustment = targets[key] - current_balance
        if adjustment != 0:
            transaction_rows.append(
                (
                    inventory_id, "ADJUSTMENT", adjustment,
                    datetime.combine(PROJECT_AS_OF_DATE, time(hour=18)),
                    None, None,
                    "Modeled physical-count reconciliation at project snapshot date.",
                )
            )

    with conn.cursor() as cur:
        for start in range(0, len(transaction_rows), BATCH_SIZE):
            execute_values(
                cur,
                f"""
                INSERT INTO {SCHEMA}.inventory_transactions
                    (inventory_id, transaction_type, quantity_change,
                     transaction_time, reference_type, reference_id, notes)
                VALUES %s;
                """,
                transaction_rows[start : start + BATCH_SIZE],
                page_size=BATCH_SIZE,
            )

        execute_values(
            cur,
            f"""
            UPDATE {SCHEMA}.inventory AS i
            SET quantity_in_stock = v.quantity_in_stock,
                last_updated = TIMESTAMP '2026-08-14 23:59:00'
            FROM (VALUES %s) AS v(store_id, product_id, quantity_in_stock)
            WHERE i.store_id = v.store_id
              AND i.product_id = v.product_id;
            """,
            [(store, product, qty) for (store, product), qty in targets.items()],
            page_size=BATCH_SIZE,
        )

    print(f"inventory_transactions loaded: {len(transaction_rows):,}")
    return len(transaction_rows)


def load_expiration_records(
    conn,
    stores: list[dict[str, Any]],
    products: list[dict[str, Any]],
    inventory_ids: dict[tuple[int, int], int],
    targets: dict[tuple[int, int], int],
) -> int:
    rows = []
    for store in stores:
        if store["opened_date"] > PROJECT_AS_OF_DATE:
            continue
        for product in products:
            shelf_life = PERISHABLE_SHELF_LIFE_DAYS.get(product["category_name"])
            key = (store["store_id"], product["product_id"])
            quantity = targets[key]
            if shelf_life is None or quantity <= 0:
                continue
            received_date = PROJECT_AS_OF_DATE - timedelta(
                days=(product["product_id"] + store["store_id"]) % 4
            )
            expiration_date = received_date + timedelta(days=shelf_life)
            rows.append(
                (
                    inventory_ids[key],
                    f"BATCH-{store['store_id']:02d}-{product['product_id']:04d}-202608",
                    max(1, quantity // 2),
                    received_date,
                    expiration_date,
                    "ACTIVE",
                )
            )

    with conn.cursor() as cur:
        if rows:
            execute_values(
                cur,
                f"""
                INSERT INTO {SCHEMA}.expiration_records
                    (inventory_id, batch_number, quantity_in_batch,
                     received_date, expiration_date, record_status)
                VALUES %s;
                """,
                rows,
                page_size=BATCH_SIZE,
            )
    print(f"expiration_records loaded: {len(rows):,}")
    return len(rows)


def validate_supply_chain(conn) -> None:
    table_names = [
        "suppliers", "supplier_products", "purchase_orders",
        "purchase_order_details", "deliveries", "inventory",
        "inventory_transactions", "expiration_records",
    ]
    checks = {
        "active_products_without_supplier": f"""
            SELECT COUNT(*) FROM {SCHEMA}.products p
            WHERE p.is_active = TRUE
              AND NOT EXISTS (
                  SELECT 1 FROM {SCHEMA}.supplier_products sp
                  WHERE sp.product_id = p.product_id
              )
        """,
        "products_without_exactly_one_preferred_supplier": f"""
            SELECT COUNT(*) FROM (
                SELECT p.product_id,
                       COUNT(*) FILTER (WHERE sp.is_preferred_supplier) AS preferred_count
                FROM {SCHEMA}.products p
                LEFT JOIN {SCHEMA}.supplier_products sp
                  ON sp.product_id = p.product_id
                WHERE p.is_active = TRUE
                GROUP BY p.product_id
                HAVING COUNT(*) FILTER (WHERE sp.is_preferred_supplier) <> 1
            ) x
        """,
        "purchase_order_orphans": f"""
            SELECT COUNT(*) FROM {SCHEMA}.purchase_orders po
            LEFT JOIN {SCHEMA}.suppliers s ON s.supplier_id = po.supplier_id
            LEFT JOIN {SCHEMA}.stores st ON st.store_id = po.store_id
            WHERE s.supplier_id IS NULL OR st.store_id IS NULL
        """,
        "purchase_detail_orphans": f"""
            SELECT COUNT(*) FROM {SCHEMA}.purchase_order_details pod
            LEFT JOIN {SCHEMA}.purchase_orders po
              ON po.purchase_order_id = pod.purchase_order_id
            LEFT JOIN {SCHEMA}.products p ON p.product_id = pod.product_id
            WHERE po.purchase_order_id IS NULL OR p.product_id IS NULL
        """,
        "delivery_orphans": f"""
            SELECT COUNT(*) FROM {SCHEMA}.deliveries d
            LEFT JOIN {SCHEMA}.purchase_order_details pod
              ON pod.purchase_order_detail_id = d.purchase_order_detail_id
            WHERE pod.purchase_order_detail_id IS NULL
        """,
        "inventory_duplicates": f"""
            SELECT COUNT(*) FROM (
                SELECT store_id, product_id
                FROM {SCHEMA}.inventory
                GROUP BY store_id, product_id
                HAVING COUNT(*) > 1
            ) x
        """,
        "negative_inventory": f"""
            SELECT COUNT(*) FROM {SCHEMA}.inventory
            WHERE quantity_in_stock < 0
        """,
        "inventory_ledger_mismatches": f"""
            SELECT COUNT(*) FROM (
                SELECT i.inventory_id, i.quantity_in_stock,
                       COALESCE(SUM(it.quantity_change), 0) AS ledger_quantity
                FROM {SCHEMA}.inventory i
                LEFT JOIN {SCHEMA}.inventory_transactions it
                  ON it.inventory_id = i.inventory_id
                GROUP BY i.inventory_id, i.quantity_in_stock
                HAVING i.quantity_in_stock <> COALESCE(SUM(it.quantity_change), 0)
            ) x
        """,
        "sales_details_without_inventory_sale": f"""
            SELECT COUNT(*) FROM {SCHEMA}.sales_details sd
            WHERE NOT EXISTS (
                SELECT 1 FROM {SCHEMA}.inventory_transactions it
                WHERE it.transaction_type = 'SALE'
                  AND it.reference_type = 'SALES_DETAIL'
                  AND it.reference_id = sd.sales_detail_id
            )
        """,
        "inventory_in_unopened_stores": f"""
            SELECT COUNT(*)
            FROM {SCHEMA}.inventory i
            JOIN {SCHEMA}.stores s ON s.store_id = i.store_id
            WHERE s.opened_date > DATE '2026-08-14'
              AND i.quantity_in_stock <> 0
        """,
        "future_deliveries_at_snapshot": f"""
            SELECT COUNT(*) FROM {SCHEMA}.deliveries
            WHERE delivery_date > DATE '2026-08-14'
        """,
        "invalid_expiration_dates": f"""
            SELECT COUNT(*) FROM {SCHEMA}.expiration_records
            WHERE expiration_date < received_date
        """,
    }

    print("\nFinal supply-chain table counts:")
    failures = {}
    with conn.cursor() as cur:
        for table_name in table_names:
            cur.execute(f"SELECT COUNT(*) FROM {SCHEMA}.{table_name};")
            print(f"  {table_name}: {cur.fetchone()[0]:,}")

        print("\nIntegrity checks (all must be zero):")
        for name, sql in checks.items():
            cur.execute(sql)
            count = cur.fetchone()[0]
            print(f"  {name}: {count}")
            if count != 0:
                failures[name] = count

    if failures:
        raise RuntimeError(f"Supply-chain validation failed: {failures}")
    print("Supply-chain validation PASSED.")


def main() -> None:
    print(f"NYC source file: {NYC_PURCHASING_CSV.name}")
    source_rows = read_nyc_source(NYC_PURCHASING_CSV)
    profile_nyc_source(source_rows)

    conn = get_connection()
    try:
        validate_prerequisites(conn)
        master = fetch_master_data(conn)
        manager_by_store = {
            row["store_id"]: row["manager_name"] for row in master["managers"]
        }
        supplier_rows, vendor_group_counts = build_supplier_evidence(source_rows)

        reset_supply_chain_tables(conn)
        suppliers = load_suppliers(conn, supplier_rows)
        update_reorder_levels(conn, master["products"])
        _, by_supplier = load_supplier_products(
            conn,
            master["products"],
            suppliers,
            vendor_group_counts,
        )
        plans = create_purchase_plan(master["stores"], suppliers, by_supplier)
        accepted_receipts = load_orders_details_deliveries(
            conn, plans, manager_by_store
        )
        inventory_ids, targets = load_inventory_master(
            conn, master["stores"], master["products"]
        )
        sales_movements = fetch_sales_movements(conn)
        load_inventory_transactions(
            conn,
            inventory_ids,
            targets,
            sales_movements,
            accepted_receipts,
        )
        load_expiration_records(
            conn,
            master["stores"],
            master["products"],
            inventory_ids,
            targets,
        )
        validate_supply_chain(conn)

        conn.commit()
        print("\nCOMMIT complete. Integrated supply-chain ETL succeeded.")
    except Exception:
        conn.rollback()
        print("\nROLLBACK complete. No partial supply-chain changes were kept.")
        raise
    finally:
        conn.close()


if __name__ == "__main__":
    main()
