/* ============================================================
   APAN 5310 Final Project - ABC Foodmart
   Performance, Read-Only Access, and Metabase Views

   Run once after all ETL and validation steps. All operations are
   idempotent: indexes use IF NOT EXISTS and views use CREATE OR
   REPLACE. No business-data rows are inserted, updated, or deleted.
   ============================================================ */

SET search_path TO abc_foodmart;


/* ============================================================
   1. Query-performance indexes
   PostgreSQL automatically indexes PK/UNIQUE constraints, but not
   every foreign key or dashboard filtering pattern.
   ============================================================ */
CREATE INDEX IF NOT EXISTS idx_sales_transactions_store_time
    ON sales_transactions (store_id, transaction_time);

CREATE INDEX IF NOT EXISTS idx_sales_transactions_customer_time
    ON sales_transactions (customer_id, transaction_time);

CREATE INDEX IF NOT EXISTS idx_sales_transactions_promotion_time
    ON sales_transactions (promotion_id, transaction_time)
    WHERE promotion_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_sales_details_product_transaction
    ON sales_details (product_id, sales_transaction_id);

CREATE INDEX IF NOT EXISTS idx_store_expenses_store_date
    ON store_expenses (store_id, expense_date);

CREATE INDEX IF NOT EXISTS idx_supplier_products_preferred_product
    ON supplier_products (product_id, supplier_id)
    WHERE is_preferred_supplier = TRUE;

CREATE INDEX IF NOT EXISTS idx_purchase_orders_store_status_date
    ON purchase_orders (store_id, order_status, order_date);

CREATE INDEX IF NOT EXISTS idx_purchase_orders_supplier_expected
    ON purchase_orders (supplier_id, expected_delivery_date);

CREATE INDEX IF NOT EXISTS idx_deliveries_detail_date
    ON deliveries (purchase_order_detail_id, delivery_date);

CREATE INDEX IF NOT EXISTS idx_inventory_transactions_inventory_time
    ON inventory_transactions (inventory_id, transaction_time);

CREATE INDEX IF NOT EXISTS idx_inventory_transactions_reference
    ON inventory_transactions (reference_type, reference_id)
    WHERE reference_type IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_expiration_active_date
    ON expiration_records (expiration_date, inventory_id)
    WHERE record_status = 'ACTIVE';

CREATE INDEX IF NOT EXISTS idx_employees_store_status
    ON employees (store_id, employment_status);

CREATE INDEX IF NOT EXISTS idx_employees_department_status
    ON employees (department_id, employment_status);

CREATE INDEX IF NOT EXISTS idx_employee_shifts_store_start
    ON employee_shifts (store_id, scheduled_start);

CREATE INDEX IF NOT EXISTS idx_employee_shifts_employee_start
    ON employee_shifts (employee_id, scheduled_start);

CREATE INDEX IF NOT EXISTS idx_attendance_status_shift
    ON attendance (attendance_status, shift_id);

CREATE INDEX IF NOT EXISTS idx_payroll_store_period
    ON payroll (store_id, pay_period_start, pay_period_end);


/* ============================================================
   2. Executive monthly performance view
   Supplier costs are modeled; contribution is a planning proxy.
   ============================================================ */
CREATE OR REPLACE VIEW vw_executive_monthly_performance AS
WITH transaction_cost AS (
    SELECT
        st.sales_transaction_id,
        st.store_id,
        st.transaction_time,
        st.subtotal_amount - st.discount_amount AS net_sales_ex_tax,
        SUM(sd.quantity * sp.supplier_price) AS estimated_cogs
    FROM sales_transactions st
    JOIN sales_details sd
      ON sd.sales_transaction_id = st.sales_transaction_id
    JOIN supplier_products sp
      ON sp.product_id = sd.product_id
     AND sp.is_preferred_supplier = TRUE
    GROUP BY
        st.sales_transaction_id,
        st.store_id,
        st.transaction_time,
        st.subtotal_amount,
        st.discount_amount
),
monthly_sales AS (
    SELECT
        store_id,
        DATE_TRUNC('month', transaction_time)::date AS performance_month,
        COUNT(*) AS transaction_count,
        SUM(net_sales_ex_tax) AS net_sales_ex_tax,
        AVG(net_sales_ex_tax) AS average_basket_ex_tax,
        SUM(estimated_cogs) AS estimated_cogs
    FROM transaction_cost
    GROUP BY store_id, DATE_TRUNC('month', transaction_time)::date
),
monthly_expenses AS (
    SELECT
        store_id,
        DATE_TRUNC('month', expense_date)::date AS performance_month,
        SUM(amount) AS operating_expenses
    FROM store_expenses
    GROUP BY store_id, DATE_TRUNC('month', expense_date)::date
),
combined AS (
    SELECT
        COALESCE(ms.store_id, me.store_id) AS store_id,
        COALESCE(ms.performance_month, me.performance_month) AS performance_month,
        COALESCE(ms.transaction_count, 0) AS transaction_count,
        COALESCE(ms.net_sales_ex_tax, 0) AS net_sales_ex_tax,
        COALESCE(ms.average_basket_ex_tax, 0) AS average_basket_ex_tax,
        COALESCE(ms.estimated_cogs, 0) AS estimated_cogs,
        COALESCE(me.operating_expenses, 0) AS operating_expenses
    FROM monthly_sales ms
    FULL OUTER JOIN monthly_expenses me
      ON me.store_id = ms.store_id
     AND me.performance_month = ms.performance_month
)
SELECT
    s.store_id,
    s.store_name,
    s.borough,
    c.performance_month,
    c.transaction_count,
    ROUND(c.net_sales_ex_tax, 2) AS net_sales_ex_tax,
    ROUND(c.average_basket_ex_tax, 2) AS average_basket_ex_tax,
    ROUND(c.estimated_cogs, 2) AS estimated_cogs,
    ROUND(c.net_sales_ex_tax - c.estimated_cogs, 2)
        AS estimated_gross_margin,
    ROUND(
        100.0 * (c.net_sales_ex_tax - c.estimated_cogs)
        / NULLIF(c.net_sales_ex_tax, 0),
        2
    ) AS estimated_gross_margin_pct,
    ROUND(c.operating_expenses, 2) AS operating_expenses,
    ROUND(
        c.net_sales_ex_tax - c.estimated_cogs - c.operating_expenses,
        2
    ) AS operating_contribution_proxy
FROM combined c
JOIN stores s ON s.store_id = c.store_id;


/* ============================================================
   3. Executive customer-segment summary (no customer PII)
   ============================================================ */
CREATE OR REPLACE VIEW vw_customer_segment_summary AS
WITH parameters AS (
    SELECT MAX(transaction_time)::date + 1 AS analysis_date
    FROM sales_transactions
),
metrics AS (
    SELECT
        c.customer_id,
        p.analysis_date - MAX(st.transaction_time)::date AS recency_days,
        COUNT(st.sales_transaction_id) AS purchase_frequency,
        SUM(st.subtotal_amount - st.discount_amount) AS monetary_value_ex_tax
    FROM customers c
    CROSS JOIN parameters p
    JOIN sales_transactions st ON st.customer_id = c.customer_id
    GROUP BY c.customer_id, p.analysis_date
),
scores AS (
    SELECT
        m.*,
        6 - NTILE(5) OVER (ORDER BY recency_days ASC) AS recency_score,
        NTILE(5) OVER (ORDER BY purchase_frequency ASC) AS frequency_score,
        NTILE(5) OVER (ORDER BY monetary_value_ex_tax ASC) AS monetary_score
    FROM metrics m
),
segments AS (
    SELECT
        *,
        CASE
            WHEN recency_score >= 4
             AND frequency_score >= 4
             AND monetary_score >= 4 THEN 'Champions'
            WHEN recency_score >= 3
             AND frequency_score >= 3 THEN 'Loyal Customers'
            WHEN recency_score <= 2
             AND frequency_score >= 3 THEN 'At Risk'
            WHEN recency_score >= 4
             AND frequency_score <= 2 THEN 'New / Low Frequency'
            ELSE 'Occasional'
        END AS customer_segment
    FROM scores
),
summary AS (
    SELECT
        customer_segment,
        COUNT(*) AS customer_count,
        SUM(monetary_value_ex_tax) AS segment_net_sales,
        AVG(purchase_frequency) AS average_purchase_frequency,
        AVG(recency_days) AS average_recency_days
    FROM segments
    GROUP BY customer_segment
)
SELECT
    customer_segment,
    customer_count,
    ROUND(
        100.0 * customer_count / SUM(customer_count) OVER (),
        2
    ) AS customer_pct,
    ROUND(segment_net_sales, 2) AS segment_net_sales,
    ROUND(
        100.0 * segment_net_sales / SUM(segment_net_sales) OVER (),
        2
    ) AS sales_pct,
    ROUND(average_purchase_frequency, 2) AS average_purchase_frequency,
    ROUND(average_recency_days, 2) AS average_recency_days
FROM summary;


/* ============================================================
   4. Store-product replenishment exception view
   Historical demand is a modeled planning baseline.
   ============================================================ */
CREATE OR REPLACE VIEW vw_replenishment_priority AS
WITH demand AS (
    SELECT
        st.store_id,
        sd.product_id,
        SUM(sd.quantity)::numeric
        / NULLIF(COUNT(DISTINCT DATE_TRUNC('month', st.transaction_time)), 0)
            AS average_monthly_units
    FROM sales_details sd
    JOIN sales_transactions st
      ON st.sales_transaction_id = sd.sales_transaction_id
    GROUP BY st.store_id, sd.product_id
),
preferred AS (
    SELECT
        sp.product_id,
        sp.supplier_id,
        sp.lead_time_days,
        sp.minimum_order_quantity
    FROM supplier_products sp
    WHERE sp.is_preferred_supplier = TRUE
),
calculated AS (
    SELECT
        s.store_id,
        s.store_name,
        p.product_id,
        p.product_name,
        c.category_name,
        i.quantity_in_stock,
        p.reorder_level,
        COALESCE(d.average_monthly_units, 0) AS average_monthly_units,
        sup.supplier_name AS preferred_supplier,
        pref.lead_time_days,
        pref.minimum_order_quantity,
        CASE
            WHEN COALESCE(d.average_monthly_units, 0) > 0
            THEN i.quantity_in_stock / (d.average_monthly_units / 30.0)
        END AS estimated_days_of_cover,
        GREATEST(
            p.reorder_level
            + CEIL(COALESCE(d.average_monthly_units, 0) / 30.0 * pref.lead_time_days)
            - i.quantity_in_stock,
            0
        ) AS raw_need
    FROM inventory i
    JOIN stores s ON s.store_id = i.store_id
    JOIN products p ON p.product_id = i.product_id
    JOIN categories c ON c.category_id = p.category_id
    JOIN preferred pref ON pref.product_id = p.product_id
    JOIN suppliers sup ON sup.supplier_id = pref.supplier_id
    LEFT JOIN demand d
      ON d.store_id = i.store_id
     AND d.product_id = i.product_id
    WHERE s.opened_date <= DATE '2026-08-14'
)
SELECT
    store_id,
    store_name,
    product_id,
    product_name,
    category_name,
    quantity_in_stock,
    reorder_level,
    ROUND(average_monthly_units, 2) AS average_monthly_units,
    preferred_supplier,
    lead_time_days,
    minimum_order_quantity,
    ROUND(estimated_days_of_cover, 1) AS estimated_days_of_cover,
    CASE
        WHEN raw_need = 0 THEN 0
        ELSE CEIL(raw_need / minimum_order_quantity::numeric)
             * minimum_order_quantity
    END AS suggested_order_quantity
FROM calculated
WHERE raw_need > 0;


/* ============================================================
   5. Supplier delivery scorecard view
   ============================================================ */
CREATE OR REPLACE VIEW vw_supplier_delivery_scorecard AS
WITH line_results AS (
    SELECT
        po.supplier_id,
        pod.purchase_order_detail_id,
        pod.quantity_ordered,
        po.expected_delivery_date,
        MIN(d.delivery_date) AS first_delivery_date,
        COUNT(d.delivery_id) AS delivery_count,
        COALESCE(SUM(d.quantity_delivered) FILTER (
            WHERE d.delivery_status IN ('ACCEPTED', 'PARTIALLY_ACCEPTED')
        ), 0) AS accepted_quantity,
        COALESCE(SUM(d.quantity_delivered) FILTER (
            WHERE d.delivery_status = 'REJECTED'
        ), 0) AS rejected_quantity
    FROM purchase_orders po
    JOIN purchase_order_details pod
      ON pod.purchase_order_id = po.purchase_order_id
    LEFT JOIN deliveries d
      ON d.purchase_order_detail_id = pod.purchase_order_detail_id
    GROUP BY
        po.supplier_id,
        pod.purchase_order_detail_id,
        pod.quantity_ordered,
        po.expected_delivery_date
),
summary AS (
    SELECT
        supplier_id,
        COUNT(*) FILTER (WHERE delivery_count > 0) AS delivered_lines,
        COUNT(*) FILTER (
            WHERE delivery_count > 0
              AND first_delivery_date <= expected_delivery_date
        ) AS on_time_lines,
        SUM(quantity_ordered) FILTER (WHERE delivery_count > 0) AS ordered_units,
        SUM(accepted_quantity) FILTER (WHERE delivery_count > 0) AS accepted_units,
        SUM(rejected_quantity) FILTER (WHERE delivery_count > 0) AS rejected_units
    FROM line_results
    GROUP BY supplier_id
)
SELECT
    s.supplier_id,
    s.supplier_name,
    sm.delivered_lines,
    sm.on_time_lines,
    ROUND(100.0 * sm.on_time_lines / NULLIF(sm.delivered_lines, 0), 2)
        AS on_time_rate_pct,
    sm.ordered_units,
    sm.accepted_units,
    ROUND(100.0 * sm.accepted_units / NULLIF(sm.ordered_units, 0), 2)
        AS accepted_fill_rate_pct,
    sm.rejected_units,
    DENSE_RANK() OVER (
        ORDER BY
            (sm.on_time_lines::numeric / NULLIF(sm.delivered_lines, 0)) DESC,
            (sm.accepted_units::numeric / NULLIF(sm.ordered_units, 0)) DESC
    ) AS supplier_performance_rank
FROM summary sm
JOIN suppliers s ON s.supplier_id = sm.supplier_id
WHERE sm.delivered_lines > 0;


/* ============================================================
   6. Near-term expiration-risk view
   ============================================================ */
CREATE OR REPLACE VIEW vw_expiration_risk AS
SELECT
    s.store_id,
    s.store_name,
    c.category_name,
    p.product_id,
    p.product_name,
    er.batch_number,
    er.quantity_in_batch,
    er.received_date,
    er.expiration_date,
    er.expiration_date - DATE '2026-08-14' AS days_until_expiration,
    ROUND(er.quantity_in_batch * p.unit_price, 2) AS retail_value_at_risk,
    CASE
        WHEN er.expiration_date < DATE '2026-08-14' THEN 'Expired'
        WHEN er.expiration_date <= DATE '2026-08-17' THEN 'Critical: 0-3 days'
        WHEN er.expiration_date <= DATE '2026-08-21' THEN 'High: 4-7 days'
        WHEN er.expiration_date <= DATE '2026-08-28' THEN 'Watch: 8-14 days'
        ELSE 'Later'
    END AS expiration_priority
FROM expiration_records er
JOIN inventory i ON i.inventory_id = er.inventory_id
JOIN stores s ON s.store_id = i.store_id
JOIN products p ON p.product_id = i.product_id
JOIN categories c ON c.category_id = p.category_id
WHERE er.record_status = 'ACTIVE';


/* ============================================================
   7. Attendance and payroll summary view
   ============================================================ */
CREATE OR REPLACE VIEW vw_store_attendance_payroll AS
WITH shift_metrics AS (
    SELECT
        sh.store_id,
        COUNT(*) AS elapsed_shifts,
        COUNT(*) FILTER (WHERE sh.shift_status = 'NO_SHOW') AS no_show_shifts,
        COUNT(*) FILTER (WHERE a.attendance_status = 'LATE') AS late_shifts,
        SUM(
            EXTRACT(EPOCH FROM (sh.scheduled_end - sh.scheduled_start)) / 3600.0
        ) AS scheduled_hours,
        SUM(
            CASE
                WHEN a.clock_in IS NOT NULL AND a.clock_out IS NOT NULL
                THEN EXTRACT(EPOCH FROM (a.clock_out - a.clock_in)) / 3600.0
                ELSE 0
            END
        ) AS worked_hours
    FROM employee_shifts sh
    LEFT JOIN attendance a ON a.shift_id = sh.shift_id
    WHERE sh.scheduled_start::date <= DATE '2026-08-14'
    GROUP BY sh.store_id
),
payroll_metrics AS (
    SELECT
        store_id,
        SUM(gross_pay) AS gross_pay,
        SUM(regular_hours + overtime_hours) AS paid_hours,
        SUM(overtime_hours) AS overtime_hours
    FROM payroll
    WHERE pay_period_start = DATE '2026-08-01'
      AND pay_period_end = DATE '2026-08-14'
    GROUP BY store_id
)
SELECT
    s.store_id,
    s.store_name,
    sm.elapsed_shifts,
    sm.no_show_shifts,
    sm.late_shifts,
    ROUND(100.0 * sm.no_show_shifts / NULLIF(sm.elapsed_shifts, 0), 2)
        AS no_show_rate_pct,
    ROUND(100.0 * sm.late_shifts / NULLIF(sm.elapsed_shifts, 0), 2)
        AS late_rate_pct,
    ROUND(sm.scheduled_hours::numeric, 2) AS scheduled_hours,
    ROUND(sm.worked_hours::numeric, 2) AS worked_hours,
    ROUND(pm.paid_hours, 2) AS paid_hours,
    ROUND(pm.overtime_hours, 2) AS overtime_hours,
    ROUND(pm.gross_pay, 2) AS gross_pay,
    ROUND(
        (pm.gross_pay / NULLIF(sm.worked_hours, 0))::numeric,
        2
    ) AS gross_pay_per_worked_hour
FROM shift_metrics sm
JOIN stores s ON s.store_id = sm.store_id
LEFT JOIN payroll_metrics pm ON pm.store_id = sm.store_id;


/* ============================================================
   8. Brooklyn opening-readiness view
   ============================================================ */
CREATE OR REPLACE VIEW vw_brooklyn_opening_readiness AS
WITH workforce AS (
    SELECT
        store_id,
        COUNT(*) FILTER (WHERE employment_status = 'ACTIVE') AS active_employees
    FROM employees
    GROUP BY store_id
),
future_schedule AS (
    SELECT
        sh.store_id,
        COUNT(*) AS planned_shifts,
        COUNT(DISTINCT sh.employee_id) AS scheduled_employees
    FROM employee_shifts sh
    JOIN stores s ON s.store_id = sh.store_id
    WHERE sh.shift_status = 'SCHEDULED'
      AND sh.scheduled_start::date >= s.opened_date
    GROUP BY sh.store_id
),
purchase_readiness AS (
    SELECT
        po.store_id,
        COUNT(DISTINCT po.purchase_order_id) AS planned_purchase_orders,
        COUNT(DISTINCT po.supplier_id) AS planned_suppliers,
        COUNT(DISTINCT pod.product_id) AS products_on_order
    FROM purchase_orders po
    JOIN purchase_order_details pod
      ON pod.purchase_order_id = po.purchase_order_id
    WHERE po.order_status IN ('PENDING', 'APPROVED', 'SHIPPED')
    GROUP BY po.store_id
),
inventory_readiness AS (
    SELECT
        store_id,
        COUNT(*) AS inventory_product_records,
        COUNT(*) FILTER (WHERE quantity_in_stock > 0) AS stocked_products
    FROM inventory
    GROUP BY store_id
),
product_total AS (
    SELECT COUNT(*) AS active_product_count
    FROM products
    WHERE is_active = TRUE
)
SELECT
    s.store_id,
    s.store_name,
    s.opened_date,
    s.opened_date - DATE '2026-08-14' AS days_until_opening,
    COALESCE(w.active_employees, 0) AS active_employees,
    COALESCE(fs.scheduled_employees, 0) AS scheduled_employees,
    COALESCE(fs.planned_shifts, 0) AS planned_shifts,
    COALESCE(pr.planned_purchase_orders, 0) AS planned_purchase_orders,
    COALESCE(pr.planned_suppliers, 0) AS planned_suppliers,
    COALESCE(pr.products_on_order, 0) AS products_on_order,
    pt.active_product_count,
    ROUND(
        100.0 * COALESCE(pr.products_on_order, 0)
        / NULLIF(pt.active_product_count, 0),
        2
    ) AS product_order_coverage_pct,
    COALESCE(ir.inventory_product_records, 0) AS inventory_product_records,
    COALESCE(ir.stocked_products, 0) AS currently_stocked_products,
    CASE
        WHEN COALESCE(w.active_employees, 0) > 0
         AND COALESCE(fs.planned_shifts, 0) > 0
        THEN 'STAFFING READY'
        ELSE 'STAFFING REVIEW REQUIRED'
    END AS staffing_status,
    CASE
        WHEN 100.0 * COALESCE(pr.products_on_order, 0)
             / NULLIF(pt.active_product_count, 0) >= 80
        THEN 'PROCUREMENT READY'
        WHEN 100.0 * COALESCE(pr.products_on_order, 0)
             / NULLIF(pt.active_product_count, 0) >= 50
        THEN 'PARTIAL PROCUREMENT COVERAGE'
        ELSE 'PROCUREMENT GAP'
    END AS procurement_status,
    CASE
        WHEN COALESCE(w.active_employees, 0) > 0
         AND COALESCE(fs.planned_shifts, 0) > 0
         AND 100.0 * COALESCE(pr.products_on_order, 0)
             / NULLIF(pt.active_product_count, 0) >= 80
        THEN 'READY'
        WHEN COALESCE(w.active_employees, 0) > 0
         AND COALESCE(fs.planned_shifts, 0) > 0
        THEN 'STAFFING READY / PROCUREMENT GAP'
        ELSE 'REVIEW REQUIRED'
    END AS readiness_status
FROM stores s
CROSS JOIN product_total pt
LEFT JOIN workforce w ON w.store_id = s.store_id
LEFT JOIN future_schedule fs ON fs.store_id = s.store_id
LEFT JOIN purchase_readiness pr ON pr.store_id = s.store_id
LEFT JOIN inventory_readiness ir ON ir.store_id = s.store_id
WHERE s.borough = 'Brooklyn'
  AND s.opened_date > DATE '2026-08-14';


/* ============================================================
   9. PostgreSQL group roles
   These are real database privileges. The database_access table is
   application metadata and does not itself grant PostgreSQL rights.
   ============================================================ */
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'abc_foodmart_analyst') THEN
        CREATE ROLE abc_foodmart_analyst NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'abc_foodmart_metabase') THEN
        CREATE ROLE abc_foodmart_metabase NOLOGIN;
    END IF;
END
$$;

GRANT CONNECT ON DATABASE abc_foodmart_final
    TO abc_foodmart_analyst, abc_foodmart_metabase;

GRANT USAGE ON SCHEMA abc_foodmart
    TO abc_foodmart_analyst, abc_foodmart_metabase;

GRANT SELECT ON ALL TABLES IN SCHEMA abc_foodmart
    TO abc_foodmart_analyst;

GRANT SELECT ON
    vw_executive_monthly_performance,
    vw_customer_segment_summary,
    vw_replenishment_priority,
    vw_supplier_delivery_scorecard,
    vw_expiration_risk,
    vw_store_attendance_payroll,
    vw_brooklyn_opening_readiness
    TO abc_foodmart_metabase;

ALTER DEFAULT PRIVILEGES IN SCHEMA abc_foodmart
    GRANT SELECT ON TABLES TO abc_foodmart_analyst;

/* Optional login example: replace the password locally and run once.
   Never commit the real password to GitHub.

CREATE ROLE metabase_service LOGIN PASSWORD 'REPLACE_LOCALLY';
GRANT abc_foodmart_metabase TO metabase_service;
*/


/* ============================================================
   10. Planner statistics and verification
   ============================================================ */
ANALYZE;

SELECT
    viewname
FROM pg_views
WHERE schemaname = 'abc_foodmart'
  AND viewname IN (
      'vw_executive_monthly_performance',
      'vw_customer_segment_summary',
      'vw_replenishment_priority',
      'vw_supplier_delivery_scorecard',
      'vw_expiration_risk',
      'vw_store_attendance_payroll',
      'vw_brooklyn_opening_readiness'
  )
ORDER BY viewname;

SELECT 'vw_executive_monthly_performance' AS view_name, COUNT(*) AS row_count
FROM vw_executive_monthly_performance
UNION ALL SELECT 'vw_customer_segment_summary', COUNT(*)
FROM vw_customer_segment_summary
UNION ALL SELECT 'vw_replenishment_priority', COUNT(*)
FROM vw_replenishment_priority
UNION ALL SELECT 'vw_supplier_delivery_scorecard', COUNT(*)
FROM vw_supplier_delivery_scorecard
UNION ALL SELECT 'vw_expiration_risk', COUNT(*)
FROM vw_expiration_risk
UNION ALL SELECT 'vw_store_attendance_payroll', COUNT(*)
FROM vw_store_attendance_payroll
UNION ALL SELECT 'vw_brooklyn_opening_readiness', COUNT(*)
FROM vw_brooklyn_opening_readiness
ORDER BY view_name;
