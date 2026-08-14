SELECT
    table_name,
    column_name,
    data_type,
    is_nullable,
    column_default
FROM information_schema.columns
WHERE table_schema = 'abc_foodmart'
  AND table_name IN (
      'stores',
      'departments',
      'positions',
      'employees',
      'categories',
      'products'
  )
ORDER BY table_name, ordinal_position;



SET search_path TO abc_foodmart;

-- 1. Five ABC Foodmart stores:
-- two established Queens stores + three planned Brooklyn stores.
INSERT INTO stores (
    store_name,
    borough,
    street_address,
    postal_code,
    phone,
    opened_date
)
VALUES
    (
        'ABC Foodmart - Flushing',
        'Queens',
        '41-01 Main Street',
        '11355',
        '718-555-0101',
        '2001-06-15'
    ),
    (
        'ABC Foodmart - Astoria',
        'Queens',
        '30-18 Broadway',
        '11106',
        '718-555-0102',
        '2008-09-01'
    ),
    (
        'ABC Foodmart - Williamsburg',
        'Brooklyn',
        '241 Bedford Avenue',
        '11211',
        '718-555-0201',
        '2026-09-01'
    ),
    (
        'ABC Foodmart - Downtown Brooklyn',
        'Brooklyn',
        '300 Ashland Place',
        '11217',
        '718-555-0202',
        '2026-10-01'
    ),
    (
        'ABC Foodmart - Bay Ridge',
        'Brooklyn',
        '7420 5th Avenue',
        '11209',
        '718-555-0203',
        '2026-11-01'
    );

-- 2. Grocery-store departments.
INSERT INTO departments (department_name, description)
VALUES
    ('Store Management', 'Store-level leadership and daily operations.'),
    ('Cashier and Customer Service', 'Checkout, customer service, and loyalty support.'),
    ('Grocery and Stocking', 'Shelf replenishment, receiving, and merchandising.'),
    ('Fresh Foods', 'Produce, dairy, meat, and perishable-food operations.'),
    ('Purchasing and Inventory', 'Supplier coordination, purchase orders, and inventory control.'),
    ('Finance and Administration', 'Expenses, payroll coordination, and administrative support.');

-- 3. Positions. Minimum and maximum rates are rule-based planning values.
INSERT INTO positions (
    position_name,
    description,
    minimum_hourly_rate,
    maximum_hourly_rate
)
VALUES
    ('Store Manager', 'Leads store operations, staffing, and performance.', 28.00, 40.00),
    ('Assistant Store Manager', 'Supports the store manager and supervises daily shifts.', 22.00, 32.00),
    ('Cashier', 'Processes customer transactions and supports loyalty enrollment.', 16.00, 21.00),
    ('Customer Service Associate', 'Handles returns, customer inquiries, and service recovery.', 17.00, 23.00),
    ('Stock Associate', 'Stocks shelves, receives goods, and supports inventory counts.', 16.00, 22.00),
    ('Fresh Foods Associate', 'Maintains produce and other perishable departments.', 17.00, 24.00),
    ('Inventory Coordinator', 'Monitors stock, purchase orders, and replenishment exceptions.', 20.00, 29.00),
    ('Administrative Coordinator', 'Supports records, payroll coordination, and store administration.', 19.00, 27.00);

-- 4. Verfication.
SET search_path TO abc_foodmart;

SELECT 'stores' AS table_name, COUNT(*) AS row_count FROM stores
UNION ALL
SELECT 'departments', COUNT(*) FROM departments
UNION ALL
SELECT 'positions', COUNT(*) FROM positions;


SELECT store_id, store_name, borough, opened_date
FROM abc_foodmart.stores
ORDER BY store_id;



---- Staging Table
SET search_path TO abc_foodmart;

DROP TABLE IF EXISTS stg_employees_raw;

CREATE TABLE stg_employees_raw (
    source_employee_id INTEGER,
    first_name VARCHAR(100),
    last_name VARCHAR(100),
    email VARCHAR(255),
    age INTEGER,
    gender VARCHAR(30),
    source_department VARCHAR(100),
    source_position VARCHAR(100),
    salary NUMERIC(12,2),
    marital_status VARCHAR(50),
    business_travel VARCHAR(50),
    attrition VARCHAR(10)
);