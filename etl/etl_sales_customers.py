import csv

import getpass

import random

from collections import defaultdict

from datetime import datetime, date

from pathlib import Path



import psycopg2

from faker import Faker



DB_CONFIG = dict(

    host="127.0.0.1",       # TODO: point at the team's shared database once set up

    dbname="abc_foodmart_final",

    user="postgres",

)

BASE_DIR = Path(__file__).resolve().parent
RAW_DATA_PATH = BASE_DIR.parent / "data" / "Groceries_dataset.csv"



fake = Faker()

Faker.seed(11)

random.seed(11)



def get_conn():
    config = DB_CONFIG.copy()
    config["password"] = getpass.getpass("PostgreSQL password: ")
    return psycopg2.connect(**config)



print("Setup complete.")
EXCLUDED_ITEMS = {

    "brandy", "liqueur", "liquor", "liquor (appetizer)", "prosecco",

    "red/blush wine", "rum", "sparkling wine", "whisky", "white wine",

}



CATEGORY_INFO = {

    "Produce": (0.79, 3.99, False), "Dairy": (2.49, 6.99, False),

    "Meat & Seafood": (3.99, 11.99, False), "Bakery": (2.49, 5.99, False),

    "Beverages": (1.29, 5.99, False), "Beer": (8.99, 14.99, False),

    "Snacks & Candy": (1.99, 4.99, False), "Pantry & Dry Goods": (1.49, 6.99, False),

    "Frozen Foods": (3.49, 6.99, False), "Household & Cleaning": (2.99, 11.99, True),

    "Personal Care": (2.99, 9.99, True), "Pet Care": (3.99, 12.99, True),

    "Paper & Sundries": (0.99, 3.99, True), "Home & Garden": (2.99, 8.99, True),

    "Other": (2.99, 6.99, True),

}  # category -> (price_low, price_high, taxable_under_ny_grocery_rules)



ITEM_CATEGORY = {

    "tropical fruit": "Produce", "pip fruit": "Produce", "other vegetables": "Produce",

    "citrus fruit": "Produce", "root vegetables": "Produce", "grapes": "Produce",

    "berries": "Produce", "onions": "Produce", "herbs": "Produce",

    "packaged fruit/vegetables": "Produce", "specialty vegetables": "Produce",

    "pickled vegetables": "Produce", "canned vegetables": "Produce",

    "frozen vegetables": "Produce", "frozen fruits": "Produce", "canned fruit": "Produce",

    "whole milk": "Dairy", "UHT-milk": "Dairy", "butter milk": "Dairy",

    "condensed milk": "Dairy", "curd": "Dairy", "curd cheese": "Dairy",

    "hard cheese": "Dairy", "soft cheese": "Dairy",

    "sliced cheese": "Dairy", "processed cheese": "Dairy", "specialty cheese": "Dairy",

    "spread cheese": "Dairy", "cream": "Dairy", "whipped/sour cream": "Dairy",

    "yogurt": "Dairy", "butter": "Dairy", "margarine": "Dairy", "domestic eggs": "Dairy",

    "cream cheese": "Dairy",

    "beef": "Meat & Seafood", "chicken": "Meat & Seafood", "pork": "Meat & Seafood",

    "turkey": "Meat & Seafood", "ham": "Meat & Seafood", "sausage": "Meat & Seafood",

    "frankfurter": "Meat & Seafood", "hamburger meat": "Meat & Seafood",

    "liver loaf": "Meat & Seafood", "organic sausage": "Meat & Seafood",

    "meat": "Meat & Seafood", "meat spreads": "Meat & Seafood",

    "frozen chicken": "Meat & Seafood", "fish": "Meat & Seafood",

    "canned fish": "Meat & Seafood", "frozen fish": "Meat & Seafood",

    "rolls/buns": "Bakery", "brown bread": "Bakery", "white bread": "Bakery",

    "pastry": "Bakery", "cake bar": "Bakery", "long life bakery product": "Bakery",

    "semi-finished bread": "Bakery", "zwieback": "Bakery", "waffles": "Bakery",

    "roll products": "Bakery",

    "soda": "Beverages", "bottled water": "Beverages", "coffee": "Beverages",

    "instant coffee": "Beverages", "tea": "Beverages", "cocoa drinks": "Beverages",

    "fruit/vegetable juice": "Beverages", "misc. beverages": "Beverages",

    "beverages": "Beverages", "syrup": "Beverages",

    "bottled beer": "Beer", "canned beer": "Beer",

    "chocolate": "Snacks & Candy", "candy": "Snacks & Candy", "chewing gum": "Snacks & Candy",

    "popcorn": "Snacks & Candy", "salty snack": "Snacks & Candy", "nut snack": "Snacks & Candy",

    "nuts/prunes": "Snacks & Candy", "specialty bar": "Snacks & Candy",

    "specialty chocolate": "Snacks & Candy", "chocolate marshmallow": "Snacks & Candy",

    "tidbits": "Snacks & Candy", "snack products": "Snacks & Candy",

    "pasta": "Pantry & Dry Goods", "rice": "Pantry & Dry Goods", "flour": "Pantry & Dry Goods",

    "sugar": "Pantry & Dry Goods", "salt": "Pantry & Dry Goods", "cereals": "Pantry & Dry Goods",

    "baking powder": "Pantry & Dry Goods", "oil": "Pantry & Dry Goods", "vinegar": "Pantry & Dry Goods",

    "spices": "Pantry & Dry Goods", "honey": "Pantry & Dry Goods", "jam": "Pantry & Dry Goods",

    "ketchup": "Pantry & Dry Goods", "mustard": "Pantry & Dry Goods", "mayonnaise": "Pantry & Dry Goods",

    "sauces": "Pantry & Dry Goods", "salad dressing": "Pantry & Dry Goods",

    "ready soups": "Pantry & Dry Goods", "soups": "Pantry & Dry Goods",

    "pudding powder": "Pantry & Dry Goods", "dessert": "Pantry & Dry Goods",

    "sweet spreads": "Pantry & Dry Goods", "Instant food products": "Pantry & Dry Goods",

    "finished products": "Pantry & Dry Goods", "cooking chocolate": "Pantry & Dry Goods",

    "artif. sweetener": "Pantry & Dry Goods", "organic products": "Pantry & Dry Goods",

    "specialty fat": "Pantry & Dry Goods",

    "ice cream": "Frozen Foods", "frozen dessert": "Frozen Foods",

    "frozen meals": "Frozen Foods", "frozen potato products": "Frozen Foods",

    "potato products": "Frozen Foods",

    "abrasive cleaner": "Household & Cleaning", "bathroom cleaner": "Household & Cleaning",

    "cleaner": "Household & Cleaning", "dish cleaner": "Household & Cleaning",

    "detergent": "Household & Cleaning", "softener": "Household & Cleaning",

    "decalcifier": "Household & Cleaning", "toilet cleaner": "Household & Cleaning",

    "rubbing alcohol": "Household & Cleaning", "napkins": "Household & Cleaning",

    "kitchen towels": "Household & Cleaning", "cling film/bags": "Household & Cleaning",

    "dishes": "Household & Cleaning", "cookware": "Household & Cleaning",

    "light bulbs": "Household & Cleaning", "candles": "Household & Cleaning",

    "shopping bags": "Household & Cleaning", "bags": "Household & Cleaning",

    "kitchen utensil": "Household & Cleaning", "house keeping products": "Household & Cleaning",

    "preservation products": "Household & Cleaning",

    "dental care": "Personal Care", "hair spray": "Personal Care", "skin care": "Personal Care",

    "make up remover": "Personal Care", "male cosmetics": "Personal Care",

    "baby cosmetics": "Personal Care", "female sanitary products": "Personal Care",

    "hygiene articles": "Personal Care", "soap": "Personal Care",

    "cat food": "Pet Care", "dog food": "Pet Care", "pet care": "Pet Care",

    "newspapers": "Paper & Sundries", "photo/film": "Paper & Sundries",

    "flower (seeds)": "Home & Garden", "flower soil/fertilizer": "Home & Garden",

    "pot plants": "Home & Garden",

    "seasonal products": "Other",

}



print(f"{len(ITEM_CATEGORY)} items categorized, {len(EXCLUDED_ITEMS)} excluded (wine/spirits)")
import pandas as pd

_df_check = pd.read_csv(RAW_DATA_PATH)

_items = set(x.strip() for x in _df_check["itemDescription"].unique())

_missing = _items - set(ITEM_CATEGORY.keys()) - EXCLUDED_ITEMS

assert not _missing, f"Uncategorized items found: {_missing}"

print(f"Coverage OK: all {len(_items)} real item names are categorized or excluded.")
STORES = [

    dict(store_name="ABC Foodmart - Flushing", borough="Queens",

         street_address="138-25 Northern Blvd", opened_date=date(1994, 3, 1)),

    dict(store_name="ABC Foodmart - Jackson Heights", borough="Queens",

         street_address="82-10 37th Ave", opened_date=date(1998, 9, 15)),

    dict(store_name="ABC Foodmart - Bay Ridge", borough="Brooklyn",

         street_address="7201 5th Ave", opened_date=date(2026, 3, 1)),

    dict(store_name="ABC Foodmart - Park Slope", borough="Brooklyn",

         street_address="365 7th Ave", opened_date=date(2026, 4, 1)),

    dict(store_name="ABC Foodmart - Bushwick", borough="Brooklyn",

         street_address="1420 Myrtle Ave", opened_date=date(2026, 5, 1)),

]

QUEENS_STORE_NAMES = [s["store_name"] for s in STORES if s["borough"] == "Queens"]



def load_stores(conn):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM stores;")

        if cur.fetchone()[0] > 0:

            print("stores: already loaded, skipping")

            return

        for s in STORES:

            cur.execute(

                "INSERT INTO stores (store_name, borough, street_address, opened_date) "

                "VALUES (%(store_name)s,%(borough)s,%(street_address)s,%(opened_date)s);", s)

    conn.commit()

    print(f"stores: loaded {len(STORES)} rows")



def ensure_placeholder_cross_module_rows(conn):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM departments;")

        if cur.fetchone()[0] == 0:

            cur.execute("INSERT INTO departments (department_name) VALUES ('Front End');")

        cur.execute("SELECT count(*) FROM positions;")

        if cur.fetchone()[0] == 0:

            cur.execute("INSERT INTO positions (position_name, minimum_hourly_rate, maximum_hourly_rate) "

                        "VALUES ('Cashier', 16.00, 20.00);")

        cur.execute("SELECT count(*) FROM employees;")

        if cur.fetchone()[0] == 0:

            cur.execute("SELECT store_id FROM stores;")

            store_ids = [r[0] for r in cur.fetchall()]

            cur.execute("SELECT department_id FROM departments LIMIT 1;")

            dept_id = cur.fetchone()[0]

            cur.execute("SELECT position_id FROM positions LIMIT 1;")

            pos_id = cur.fetchone()[0]

            for store_id in store_ids:

                for _ in range(3):

                    cur.execute(

                        "INSERT INTO employees (store_id, department_id, position_id, "

                        "first_name, last_name, email, hire_date) VALUES (%s,%s,%s,%s,%s,%s,%s);",

                        (store_id, dept_id, pos_id, fake.first_name(), fake.last_name(),

                         fake.unique.email(), "2013-06-01"))

            print("  [placeholder] inserted temporary employees for standalone testing")

    conn.commit()



conn = get_conn()

load_stores(conn)

ensure_placeholder_cross_module_rows(conn)
def read_raw_rows(path):

    with open(path, newline="") as f:

        reader = csv.DictReader(f)

        rows = []

        for r in reader:

            item = r["itemDescription"].strip()

            if item in EXCLUDED_ITEMS:

                continue

            rows.append({

                "member_number": int(r["Member_number"]),

                "date": datetime.strptime(r["Date"], "%d-%m-%Y").date(),

                "item": item,

            })

        return rows



raw_rows = read_raw_rows(RAW_DATA_PATH)

print(f"read {len(raw_rows)} real item-rows after removing wine/spirits items "

      f"(source had {len(_df_check)} total)")
def load_categories_and_products(conn, raw_rows):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM categories;")

        if cur.fetchone()[0] > 0:

            print("categories/products: already loaded, skipping")

            cur.execute("SELECT product_id, product_name FROM products;")

            return {name: pid for pid, name in cur.fetchall()}

        category_ids = {}

        for cat_name in CATEGORY_INFO:

            cur.execute("INSERT INTO categories (category_name) VALUES (%s) RETURNING category_id;", (cat_name,))

            category_ids[cat_name] = cur.fetchone()[0]

        items_seen = sorted({r["item"] for r in raw_rows})

        product_ids = {}

        for item in items_seen:

            cat_name = ITEM_CATEGORY[item]

            lo, hi = CATEGORY_INFO[cat_name][0], CATEGORY_INFO[cat_name][1]

            price = round(random.uniform(lo, hi), 2)

            cur.execute("INSERT INTO products (category_id, product_name, unit_price) "

                        "VALUES (%s,%s,%s) RETURNING product_id;", (category_ids[cat_name], item, price))

            product_ids[item] = cur.fetchone()[0]

    conn.commit()

    print(f"categories: loaded {len(category_ids)} rows")

    print(f"products: loaded {len(product_ids)} rows (from real item catalog)")

    return product_ids



product_ids = load_categories_and_products(conn, raw_rows)


def validate_product_ids(conn):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("""

            SELECT COUNT(*) AS product_rows,

                   COUNT(DISTINCT product_id) AS unique_product_ids

            FROM products;

        """)

        product_rows, unique_product_ids = cur.fetchone()

    duplicate_product_ids = product_rows - unique_product_ids

    if duplicate_product_ids != 0:

        raise RuntimeError(

            f"Product ID validation failed: {duplicate_product_ids} duplicate IDs found."

        )

    print(

        "Product ID validation passed: "

        f"{product_rows} product rows, {unique_product_ids} unique product IDs, "

        "0 duplicates."

    )


validate_product_ids(conn)
def load_customers_from_raw(conn, raw_rows):

    distinct_members = sorted({r["member_number"] for r in raw_rows})

    mapping = {}

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM customers;")

        if cur.fetchone()[0] > 0:

            print("customers: already loaded, skipping")

            cur.execute("SELECT customer_id FROM customers ORDER BY customer_id;")

            return dict(zip(distinct_members, [r[0] for r in cur.fetchall()]))

        for member_no in distinct_members:

            cur.execute(

                "INSERT INTO customers (first_name, last_name, email, signup_date) "

                "VALUES (%s,%s,%s,%s) RETURNING customer_id;",

                (fake.first_name(), fake.last_name(), fake.unique.email(),

                 fake.date_between(start_date=date(2013, 1, 1), end_date=date(2014, 12, 31))))

            mapping[member_no] = cur.fetchone()[0]

    conn.commit()

    print(f"customers: loaded {len(mapping)} rows (1 per real Member_number)")

    return mapping



customer_map = load_customers_from_raw(conn, raw_rows)
def load_loyalty_accounts(conn, customer_ids):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM loyalty_accounts;")

        if cur.fetchone()[0] > 0:

            print("loyalty_accounts: already loaded, skipping")

            return

        enrolled = random.sample(customer_ids, k=int(len(customer_ids) * 0.4))

        tiers = ["BRONZE"] * 6 + ["SILVER"] * 3 + ["GOLD"] * 1

        for cid in enrolled:

            cur.execute("INSERT INTO loyalty_accounts (customer_id, points_balance, tier) VALUES (%s,%s,%s);",

                        (cid, random.randint(0, 4000), random.choice(tiers)))

    conn.commit()

    print(f"loyalty_accounts: enrolled {len(enrolled)} of {len(customer_ids)} customers")



load_loyalty_accounts(conn, list(customer_map.values()))



# Promotions are re-dated to fall inside the real data's actual 2014-2015 range.

PROMOTIONS = [

    dict(promotion_name="New Year Fresh Start Sale", discount_type="PERCENTAGE", discount_value=10.00,

         start_date=date(2014, 1, 1), end_date=date(2014, 1, 31)),

    dict(promotion_name="Spring Cleaning Household Sale", discount_type="PERCENTAGE", discount_value=15.00,

         start_date=date(2014, 3, 1), end_date=date(2014, 3, 31)),

    dict(promotion_name="$5 Off $50 Purchase", discount_type="FIXED_AMOUNT", discount_value=5.00,

         start_date=date(2014, 5, 1), end_date=date(2014, 5, 31)),

    dict(promotion_name="Summer Grilling Sale", discount_type="PERCENTAGE", discount_value=12.00,

         start_date=date(2014, 7, 1), end_date=date(2014, 7, 31)),

    dict(promotion_name="Back to School Pantry Sale", discount_type="PERCENTAGE", discount_value=10.00,

         start_date=date(2014, 9, 1), end_date=date(2014, 9, 30)),

    dict(promotion_name="Thanksgiving Feast Sale", discount_type="PERCENTAGE", discount_value=15.00,

         start_date=date(2014, 11, 1), end_date=date(2014, 11, 30)),

    dict(promotion_name="New Year Fresh Start Sale - 2015", discount_type="PERCENTAGE", discount_value=10.00,

         start_date=date(2015, 1, 1), end_date=date(2015, 1, 31)),

    dict(promotion_name="$10 Off $75 Purchase", discount_type="FIXED_AMOUNT", discount_value=10.00,

         start_date=date(2015, 3, 1), end_date=date(2015, 3, 31)),

    dict(promotion_name="Memorial Day BBQ Sale", discount_type="PERCENTAGE", discount_value=18.00,

         start_date=date(2015, 5, 15), end_date=date(2015, 5, 31)),

    dict(promotion_name="Summer Grilling Sale - 2015", discount_type="PERCENTAGE", discount_value=12.00,

         start_date=date(2015, 7, 1), end_date=date(2015, 7, 31)),

    dict(promotion_name="Back to School Pantry Sale - 2015", discount_type="PERCENTAGE", discount_value=10.00,

         start_date=date(2015, 9, 1), end_date=date(2015, 9, 30)),

    dict(promotion_name="Thanksgiving Feast Sale - 2015", discount_type="PERCENTAGE", discount_value=15.00,

         start_date=date(2015, 11, 1), end_date=date(2015, 11, 30)),

]



def load_promotions(conn):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM promotions;")

        if cur.fetchone()[0] > 0:

            print("promotions: already loaded, skipping")

            cur.execute("SELECT promotion_id, promotion_name, discount_type, discount_value, "

                        "start_date, end_date FROM promotions;")

            cols = ["promotion_id", "promotion_name", "discount_type", "discount_value", "start_date", "end_date"]

            return [dict(zip(cols, row)) for row in cur.fetchall()]

        loaded = []

        for p in PROMOTIONS:

            cur.execute("INSERT INTO promotions (promotion_name, discount_type, discount_value, "

                        "start_date, end_date) VALUES (%(promotion_name)s,%(discount_type)s,"

                        "%(discount_value)s,%(start_date)s,%(end_date)s) RETURNING promotion_id;", p)

            p = dict(p); p["promotion_id"] = cur.fetchone()[0]; loaded.append(p)

    conn.commit()

    print(f"promotions: loaded {len(loaded)} rows")

    return loaded



promotions = load_promotions(conn)



def find_active_promotion(promotions, txn_date):

    for p in promotions:

        if p["start_date"] <= txn_date <= p["end_date"] and random.random() < 0.3:

            return p

    return None
def home_store_for_member(member_number):

    idx = member_number % len(QUEENS_STORE_NAMES)

    return QUEENS_STORE_NAMES[idx]



NY_SALES_TAX_RATE = 0.08875



def load_sales(conn, raw_rows, customer_map, product_ids, promotions):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM sales_transactions;")

        if cur.fetchone()[0] > 0:

            print("sales_transactions: already loaded, skipping")

            return

        cur.execute("SELECT store_id, store_name FROM stores;")

        store_by_name = {name: sid for sid, name in cur.fetchall()}

        cur.execute("SELECT employee_id FROM employees;")

        employee_ids = [r[0] for r in cur.fetchall()]



    baskets = defaultdict(list)

    for r in raw_rows:

        baskets[(r["member_number"], r["date"])].append(r["item"])



    n_txns, n_lines = 0, 0

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        for (member_no, txn_date), item_list in baskets.items():

            store_id = store_by_name[home_store_for_member(member_no)]

            customer_id = customer_map[member_no]

            employee_id = random.choice(employee_ids)

            txn_time = datetime.combine(txn_date, datetime.min.time()).replace(

                hour=random.randint(8, 20), minute=random.randint(0, 59))



            promo = find_active_promotion(promotions, txn_date)

            promo_id = promo["promotion_id"] if promo else None



            line_prices = []

            for item in item_list:

                cur.execute("SELECT unit_price FROM products WHERE product_id = %s;", (product_ids[item],))

                line_prices.append(float(cur.fetchone()[0]))

            raw_subtotal = sum(line_prices)



            discount_amount = 0.0

            if promo:

                if promo["discount_type"] == "PERCENTAGE":

                    discount_amount = round(raw_subtotal * float(promo["discount_value"]) / 100, 2)

                else:

                    discount_amount = min(float(promo["discount_value"]), raw_subtotal)



            tax_amount = 0.0

            for item, price in zip(item_list, line_prices):

                if CATEGORY_INFO[ITEM_CATEGORY[item]][2]:

                    tax_amount += price * NY_SALES_TAX_RATE

            tax_amount = round(tax_amount, 2)



            cur.execute(

                "INSERT INTO sales_transactions (store_id, customer_id, employee_id, promotion_id, "

                "transaction_time) VALUES (%s,%s,%s,%s,%s) RETURNING sales_transaction_id;",

                (store_id, customer_id, employee_id, promo_id, txn_time))

            txn_id = cur.fetchone()[0]



            for item, price in zip(item_list, line_prices):

                cur.execute(

                    "INSERT INTO sales_details (sales_transaction_id, product_id, quantity, unit_price) "

                    "VALUES (%s,%s,%s,%s);", (txn_id, product_ids[item], 1, price))

                n_lines += 1



            cur.execute(

                "UPDATE sales_transactions SET discount_amount = %s, tax_amount = %s, "

                "total_amount = subtotal_amount - %s + %s WHERE sales_transaction_id = %s;",

                (discount_amount, tax_amount, discount_amount, tax_amount, txn_id))

            n_txns += 1

            if n_txns % 2000 == 0:

                conn.commit()

                print(f"  ... {n_txns} transactions loaded so far")

    conn.commit()

    print(f"sales_transactions: loaded {n_txns} real transactions, {n_lines} line items")



load_sales(conn, raw_rows, customer_map, product_ids, promotions)
PAYMENT_METHOD_WEIGHTS = [

    ("CREDIT_CARD", 0.45), ("DEBIT_CARD", 0.25), ("CASH", 0.20),

    ("MOBILE_PAYMENT", 0.08), ("GIFT_CARD", 0.02),

]



def weighted_choice(weighted_pairs):

    labels, weights = zip(*weighted_pairs)

    return random.choices(labels, weights=weights, k=1)[0]



def load_payments(conn):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM payments;")

        if cur.fetchone()[0] > 0:

            print("payments: already loaded, skipping")

            return

        cur.execute("SELECT sales_transaction_id, total_amount, transaction_time FROM sales_transactions;")

        txns = cur.fetchall()

        n = 0

        for txn_id, total_amount, txn_time in txns:

            total_amount = float(total_amount)

            if total_amount > 40 and random.random() < 0.08:

                first_amt = round(total_amount * random.uniform(0.3, 0.7), 2)

                second_amt = round(total_amount - first_amt, 2)

                for amt in (first_amt, second_amt):

                    cur.execute("INSERT INTO payments (sales_transaction_id, payment_method, amount, payment_time) "

                                "VALUES (%s,%s,%s,%s);", (txn_id, weighted_choice(PAYMENT_METHOD_WEIGHTS), amt, txn_time))

                    n += 1

            else:

                cur.execute("INSERT INTO payments (sales_transaction_id, payment_method, amount, payment_time) "

                            "VALUES (%s,%s,%s,%s);", (txn_id, weighted_choice(PAYMENT_METHOD_WEIGHTS), total_amount, txn_time))

                n += 1

            if n % 5000 == 0:

                conn.commit()

    conn.commit()

    print(f"payments: loaded {n} rows for {len(txns)} transactions")



load_payments(conn)



def load_store_expenses(conn):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute("SELECT count(*) FROM store_expenses;")

        if cur.fetchone()[0] > 0:

            print("store_expenses: already loaded, skipping")

            return

        cur.execute("SELECT store_id, opened_date FROM stores;")

        stores = cur.fetchall()

        months = [date(y, m, 1) for y in (2014, 2015) for m in range(1, 13)]

        ranges = {"RENT": (9000, 16000, 1.0), "UTILITIES": (1500, 3200, 1.0),

                  "LABOR": (14000, 26000, 1.0), "MAINTENANCE": (400, 2200, 0.6),

                  "MARKETING": (300, 1800, 0.5)}

        n = 0

        for store_id, opened_date in stores:

            for month in months:

                if month < opened_date:

                    continue

                for expense_type, (lo, hi, prob) in ranges.items():

                    if random.random() > prob:

                        continue

                    cur.execute("INSERT INTO store_expenses (store_id, expense_type, amount, expense_date) "

                                "VALUES (%s,%s,%s,%s);", (store_id, expense_type, round(random.uniform(lo, hi), 2), month))

                    n += 1

    conn.commit()

    print(f"store_expenses: loaded {n} rows")



load_store_expenses(conn)

print("\nAll loaders complete.")
def check(sql, label):

    with conn.cursor() as cur:

        cur.execute("SET search_path TO abc_foodmart;")

        cur.execute(sql)

        result = cur.fetchone()[0]

        print(f"{label}: {result}")

        return result



check("SELECT count(*) FROM sales_transactions WHERE subtotal_amount < 0 OR discount_amount < 0 "

      "OR tax_amount < 0 OR total_amount < 0;", "Negative totals (expect 0)")



check("SELECT count(*) FROM sales_transactions st WHERE st.subtotal_amount <> "

      "(SELECT COALESCE(SUM(quantity*unit_price),0) FROM sales_details sd "

      "WHERE sd.sales_transaction_id = st.sales_transaction_id);",

      "Trigger/subtotal mismatches (expect 0)")



check("SELECT count(*) FROM sales_transactions st WHERE ROUND(st.total_amount,2) <> "

      "ROUND((SELECT COALESCE(SUM(amount),0) FROM payments p "

      "WHERE p.sales_transaction_id = st.sales_transaction_id),2);",

      "Payment/total mismatches (expect 0)")



check("SELECT count(*) FROM sales_transactions st JOIN stores s ON s.store_id = st.store_id "

      "WHERE s.borough = 'Brooklyn';", "Transactions at Brooklyn stores (expect 0 -- didn't exist in 2014-2015)")
for table in ["stores", "customers", "loyalty_accounts", "promotions",

              "sales_transactions", "sales_details", "payments", "store_expenses",

              "categories", "products"]:

    check(f"SELECT count(*) FROM {table};", table)
with conn.cursor() as cur:

    cur.execute("SET search_path TO abc_foodmart;")

    cur.execute("""

        SELECT s.store_name, s.borough, count(*) AS txns, round(sum(st.total_amount)::numeric,2) AS revenue

        FROM sales_transactions st JOIN stores s ON s.store_id = st.store_id

        GROUP BY s.store_name, s.borough ORDER BY revenue DESC NULLS LAST;

    """)

    for row in cur.fetchall():

        print(row)
with conn.cursor() as cur:

    cur.execute("SET search_path TO abc_foodmart;")

    cur.execute("""

        SELECT p.product_name, c.category_name, count(*) AS times_sold,

               round(sum(sd.quantity*sd.unit_price)::numeric,2) AS revenue

        FROM sales_details sd

        JOIN products p ON p.product_id = sd.product_id

        JOIN categories c ON c.category_id = p.category_id

        GROUP BY p.product_name, c.category_name

        ORDER BY revenue DESC LIMIT 5;

    """)

    for row in cur.fetchall():

        print(row)



conn.close()

print("\nDone. Connection closed.")
