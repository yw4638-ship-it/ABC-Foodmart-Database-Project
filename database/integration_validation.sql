/* ============================================================
   APAN 5310 Final Project - ABC Foodmart
   Full-System Integration Validation

   Run after all three ETL modules. Query 1 reports the official
   27-table row counts. Query 2 returns PASS only when each tested
   business/integration issue count is zero.
   ============================================================ */

SET search_path TO abc_foodmart;


/* ============================================================
   1. Official 27-table row counts
   ============================================================ */
SELECT 'stores' AS table_name, COUNT(*) AS row_count FROM stores
UNION ALL SELECT 'customers', COUNT(*) FROM customers
UNION ALL SELECT 'loyalty_accounts', COUNT(*) FROM loyalty_accounts
UNION ALL SELECT 'promotions', COUNT(*) FROM promotions
UNION ALL SELECT 'sales_transactions', COUNT(*) FROM sales_transactions
UNION ALL SELECT 'sales_details', COUNT(*) FROM sales_details
UNION ALL SELECT 'payments', COUNT(*) FROM payments
UNION ALL SELECT 'store_expenses', COUNT(*) FROM store_expenses
UNION ALL SELECT 'categories', COUNT(*) FROM categories
UNION ALL SELECT 'products', COUNT(*) FROM products
UNION ALL SELECT 'suppliers', COUNT(*) FROM suppliers
UNION ALL SELECT 'supplier_products', COUNT(*) FROM supplier_products
UNION ALL SELECT 'purchase_orders', COUNT(*) FROM purchase_orders
UNION ALL SELECT 'purchase_order_details', COUNT(*) FROM purchase_order_details
UNION ALL SELECT 'deliveries', COUNT(*) FROM deliveries
UNION ALL SELECT 'inventory', COUNT(*) FROM inventory
UNION ALL SELECT 'inventory_transactions', COUNT(*) FROM inventory_transactions
UNION ALL SELECT 'expiration_records', COUNT(*) FROM expiration_records
UNION ALL SELECT 'departments', COUNT(*) FROM departments
UNION ALL SELECT 'positions', COUNT(*) FROM positions
UNION ALL SELECT 'employees', COUNT(*) FROM employees
UNION ALL SELECT 'store_managers', COUNT(*) FROM store_managers
UNION ALL SELECT 'employee_shifts', COUNT(*) FROM employee_shifts
UNION ALL SELECT 'attendance', COUNT(*) FROM attendance
UNION ALL SELECT 'time_off_requests', COUNT(*) FROM time_off_requests
UNION ALL SELECT 'payroll', COUNT(*) FROM payroll
UNION ALL SELECT 'database_access', COUNT(*) FROM database_access
ORDER BY table_name;


/* ============================================================
   2. Consolidated cross-module integrity checks
   Every issue_count must be zero and every validation_status PASS.
   ============================================================ */
WITH checks AS (
    SELECT
        'Products'::text AS validation_domain,
        'Duplicate product_id'::text AS check_name,
        (COUNT(*) - COUNT(DISTINCT product_id))::bigint AS issue_count
    FROM products

    UNION ALL
    SELECT
        'Sales'::text AS validation_domain,
        'Sales subtotal does not equal detail total'::text AS check_name,
        COUNT(*)::bigint AS issue_count
    FROM sales_transactions st
    LEFT JOIN (
        SELECT
            sales_transaction_id,
            SUM(quantity * unit_price) AS detail_subtotal
        FROM sales_details
        GROUP BY sales_transaction_id
    ) dt
      ON dt.sales_transaction_id = st.sales_transaction_id
    WHERE ABS(st.subtotal_amount - COALESCE(dt.detail_subtotal, 0)) > 0.01

    UNION ALL
    SELECT
        'Sales',
        'Payment total does not equal transaction total',
        COUNT(*)
    FROM sales_transactions st
    LEFT JOIN (
        SELECT sales_transaction_id, SUM(amount) AS paid_amount
        FROM payments
        GROUP BY sales_transaction_id
    ) p
      ON p.sales_transaction_id = st.sales_transaction_id
    WHERE ABS(st.total_amount - COALESCE(p.paid_amount, 0)) > 0.01

    UNION ALL
    SELECT
        'Sales',
        'Transaction predates assigned store opening',
        COUNT(*)
    FROM sales_transactions st
    JOIN stores s ON s.store_id = st.store_id
    WHERE st.transaction_time::date < s.opened_date

    UNION ALL
    SELECT
        'Sales + Inventory',
        'Sales detail lacks exactly one inventory SALE movement',
        COUNT(*)
    FROM (
        SELECT
            sd.sales_detail_id,
            COUNT(it.inventory_transaction_id) AS movement_count
        FROM sales_details sd
        LEFT JOIN inventory_transactions it
          ON it.reference_type = 'SALES_DETAIL'
         AND it.reference_id = sd.sales_detail_id
         AND it.transaction_type = 'SALE'
        GROUP BY sd.sales_detail_id
        HAVING COUNT(it.inventory_transaction_id) <> 1
    ) x

    UNION ALL
    SELECT
        'Products + Suppliers',
        'Active product has no supplier relationship',
        COUNT(*)
    FROM products p
    WHERE p.is_active = TRUE
      AND NOT EXISTS (
          SELECT 1
          FROM supplier_products sp
          WHERE sp.product_id = p.product_id
      )

    UNION ALL
    SELECT
        'Products + Suppliers',
        'Product does not have exactly one preferred supplier',
        COUNT(*)
    FROM (
        SELECT
            p.product_id,
            COUNT(*) FILTER (WHERE sp.is_preferred_supplier) AS preferred_count
        FROM products p
        LEFT JOIN supplier_products sp
          ON sp.product_id = p.product_id
        WHERE p.is_active = TRUE
        GROUP BY p.product_id
        HAVING COUNT(*) FILTER (WHERE sp.is_preferred_supplier) <> 1
    ) x

    UNION ALL
    SELECT
        'Purchasing',
        'Purchase-order product is not offered by its supplier',
        COUNT(*)
    FROM purchase_order_details pod
    JOIN purchase_orders po
      ON po.purchase_order_id = pod.purchase_order_id
    LEFT JOIN supplier_products sp
      ON sp.supplier_id = po.supplier_id
     AND sp.product_id = pod.product_id
    WHERE sp.product_id IS NULL

    UNION ALL
    SELECT
        'Purchasing',
        'Accepted delivered quantity exceeds ordered quantity',
        COUNT(*)
    FROM purchase_order_details pod
    JOIN (
        SELECT
            purchase_order_detail_id,
            SUM(quantity_delivered) FILTER (
                WHERE delivery_status IN ('ACCEPTED', 'PARTIALLY_ACCEPTED')
            ) AS accepted_quantity
        FROM deliveries
        GROUP BY purchase_order_detail_id
    ) d
      ON d.purchase_order_detail_id = pod.purchase_order_detail_id
    WHERE COALESCE(d.accepted_quantity, 0) > pod.quantity_ordered

    UNION ALL
    SELECT
        'Purchasing',
        'Delivery occurs after the 2026-08-14 data snapshot',
        COUNT(*)
    FROM deliveries
    WHERE delivery_date > DATE '2026-08-14'

    UNION ALL
    SELECT
        'Inventory',
        'Duplicate store-product inventory record',
        COUNT(*)
    FROM (
        SELECT store_id, product_id
        FROM inventory
        GROUP BY store_id, product_id
        HAVING COUNT(*) > 1
    ) x

    UNION ALL
    SELECT
        'Inventory',
        'Negative current inventory',
        COUNT(*)
    FROM inventory
    WHERE quantity_in_stock < 0

    UNION ALL
    SELECT
        'Inventory',
        'Inventory snapshot does not equal transaction ledger',
        COUNT(*)
    FROM (
        SELECT
            i.inventory_id,
            i.quantity_in_stock,
            COALESCE(SUM(it.quantity_change), 0) AS ledger_quantity
        FROM inventory i
        LEFT JOIN inventory_transactions it
          ON it.inventory_id = i.inventory_id
        GROUP BY i.inventory_id, i.quantity_in_stock
        HAVING i.quantity_in_stock <> COALESCE(SUM(it.quantity_change), 0)
    ) x

    UNION ALL
    SELECT
        'Inventory + Expansion',
        'Unopened Brooklyn store has nonzero current inventory',
        COUNT(*)
    FROM inventory i
    JOIN stores s ON s.store_id = i.store_id
    WHERE s.opened_date > DATE '2026-08-14'
      AND i.quantity_in_stock <> 0

    UNION ALL
    SELECT
        'Inventory',
        'Expiration date precedes received date',
        COUNT(*)
    FROM expiration_records
    WHERE received_date IS NOT NULL
      AND expiration_date < received_date

    UNION ALL
    SELECT
        'HR',
        'Employee shift assigned to a different store',
        COUNT(*)
    FROM employee_shifts sh
    JOIN employees e ON e.employee_id = sh.employee_id
    WHERE sh.store_id <> e.store_id

    UNION ALL
    SELECT
        'HR',
        'Shift occurs before hire/store opening or after termination',
        COUNT(*)
    FROM employee_shifts sh
    JOIN employees e ON e.employee_id = sh.employee_id
    JOIN stores s ON s.store_id = sh.store_id
    WHERE sh.scheduled_start::date < e.hire_date
       OR sh.scheduled_start::date < s.opened_date
       OR (
           e.termination_date IS NOT NULL
           AND sh.scheduled_start::date > e.termination_date
       )

    UNION ALL
    SELECT
        'HR',
        'Attendance recorded for a future scheduled shift',
        COUNT(*)
    FROM attendance a
    JOIN employee_shifts sh ON sh.shift_id = a.shift_id
    WHERE sh.scheduled_start::date > DATE '2026-08-14'

    UNION ALL
    SELECT
        'HR',
        'Attendance and shift status disagree',
        COUNT(*)
    FROM attendance a
    JOIN employee_shifts sh ON sh.shift_id = a.shift_id
    WHERE (a.attendance_status = 'ABSENT' AND sh.shift_status <> 'NO_SHOW')
       OR (
           a.attendance_status IN ('PRESENT', 'LATE')
           AND sh.shift_status <> 'COMPLETED'
       )

    UNION ALL
    SELECT
        'HR',
        'Payroll gross-pay formula mismatch',
        COUNT(*)
    FROM payroll
    WHERE ABS(
        gross_pay
        - (regular_hours * hourly_rate + overtime_hours * hourly_rate * 1.5)
    ) > 0.01

    UNION ALL
    SELECT
        'HR',
        'Non-manager employee has no manager assignment',
        COUNT(*)
    FROM employees e
    WHERE e.manager_id IS NULL
      AND NOT EXISTS (
          SELECT 1
          FROM store_managers sm
          WHERE sm.employee_id = e.employee_id
            AND sm.end_date IS NULL
      )

    UNION ALL
    SELECT
        'HR + Access',
        'Database-access employee is terminated',
        COUNT(*)
    FROM database_access da
    JOIN employees e ON e.employee_id = da.employee_id
    WHERE da.is_active = TRUE
      AND e.employment_status = 'TERMINATED'

    UNION ALL
    SELECT
        'Expansion',
        'Historical sales assigned to a not-yet-open Brooklyn store',
        COUNT(*)
    FROM sales_transactions st
    JOIN stores s ON s.store_id = st.store_id
    WHERE s.borough = 'Brooklyn'
      AND st.transaction_time::date < s.opened_date
)
SELECT
    validation_domain,
    check_name,
    issue_count,
    CASE WHEN issue_count = 0 THEN 'PASS' ELSE 'FAIL' END AS validation_status
FROM checks
ORDER BY validation_domain, check_name;


/* ============================================================
   3. Compact final certification summary
   Expected: 27 populated official tables and zero empty tables.
   ============================================================ */
WITH official_counts(table_name, row_count) AS (
    VALUES
        ('stores', (SELECT COUNT(*) FROM stores)),
        ('customers', (SELECT COUNT(*) FROM customers)),
        ('loyalty_accounts', (SELECT COUNT(*) FROM loyalty_accounts)),
        ('promotions', (SELECT COUNT(*) FROM promotions)),
        ('sales_transactions', (SELECT COUNT(*) FROM sales_transactions)),
        ('sales_details', (SELECT COUNT(*) FROM sales_details)),
        ('payments', (SELECT COUNT(*) FROM payments)),
        ('store_expenses', (SELECT COUNT(*) FROM store_expenses)),
        ('categories', (SELECT COUNT(*) FROM categories)),
        ('products', (SELECT COUNT(*) FROM products)),
        ('suppliers', (SELECT COUNT(*) FROM suppliers)),
        ('supplier_products', (SELECT COUNT(*) FROM supplier_products)),
        ('purchase_orders', (SELECT COUNT(*) FROM purchase_orders)),
        ('purchase_order_details', (SELECT COUNT(*) FROM purchase_order_details)),
        ('deliveries', (SELECT COUNT(*) FROM deliveries)),
        ('inventory', (SELECT COUNT(*) FROM inventory)),
        ('inventory_transactions', (SELECT COUNT(*) FROM inventory_transactions)),
        ('expiration_records', (SELECT COUNT(*) FROM expiration_records)),
        ('departments', (SELECT COUNT(*) FROM departments)),
        ('positions', (SELECT COUNT(*) FROM positions)),
        ('employees', (SELECT COUNT(*) FROM employees)),
        ('store_managers', (SELECT COUNT(*) FROM store_managers)),
        ('employee_shifts', (SELECT COUNT(*) FROM employee_shifts)),
        ('attendance', (SELECT COUNT(*) FROM attendance)),
        ('time_off_requests', (SELECT COUNT(*) FROM time_off_requests)),
        ('payroll', (SELECT COUNT(*) FROM payroll)),
        ('database_access', (SELECT COUNT(*) FROM database_access))
)
SELECT
    COUNT(*) AS official_table_count,
    COUNT(*) FILTER (WHERE row_count > 0) AS populated_table_count,
    COUNT(*) FILTER (WHERE row_count = 0) AS empty_table_count,
    SUM(row_count) AS total_rows_across_official_tables,
    CASE
        WHEN COUNT(*) = 27
         AND COUNT(*) FILTER (WHERE row_count = 0) = 0
        THEN 'PASS'
        ELSE 'FAIL'
    END AS population_status
FROM official_counts;
