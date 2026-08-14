/* ============================================================
   APAN 5310 Final Project - ABC Foodmart
   12 Advanced Analytical Procedures

   PostgreSQL schema: abc_foodmart
   Project data snapshot: 2026-08-14

   These procedures go beyond simple counts/averages by using CTEs,
   window functions, conditional aggregation, cross-module joins,
   ranking, cohort/RFM logic, market-basket metrics, operational
   cost estimates, and exception prioritization.
   ============================================================ */

SET search_path TO abc_foodmart;


/* ============================================================
   Procedure 1 - Monthly Store Sales and Month-over-Month Growth
   Decision: Which operating store is growing or declining, and is
   the change driven by transactions or basket size?
   Metabase: multi-series line chart; month on X, net sales by store.
   ============================================================ */
WITH monthly_store_sales AS (
    SELECT
        st.store_id,
        DATE_TRUNC('month', st.transaction_time)::date AS sales_month,
        COUNT(*) AS transaction_count,
        SUM(st.subtotal_amount - st.discount_amount) AS net_sales_ex_tax,
        AVG(st.subtotal_amount - st.discount_amount) AS average_basket_ex_tax,
        SUM(st.discount_amount) AS discount_cost
    FROM sales_transactions st
    GROUP BY st.store_id, DATE_TRUNC('month', st.transaction_time)::date
),
with_prior AS (
    SELECT
        mss.*,
        LAG(net_sales_ex_tax) OVER (
            PARTITION BY store_id ORDER BY sales_month
        ) AS prior_month_net_sales
    FROM monthly_store_sales mss
)
SELECT
    s.store_name,
    wp.sales_month,
    wp.transaction_count,
    ROUND(wp.net_sales_ex_tax, 2) AS net_sales_ex_tax,
    ROUND(wp.average_basket_ex_tax, 2) AS average_basket_ex_tax,
    ROUND(wp.discount_cost, 2) AS discount_cost,
    ROUND(
        100.0 * (wp.net_sales_ex_tax - wp.prior_month_net_sales)
        / NULLIF(wp.prior_month_net_sales, 0),
        2
    ) AS month_over_month_growth_pct
FROM with_prior wp
JOIN stores s ON s.store_id = wp.store_id
ORDER BY s.store_name, wp.sales_month;


/* ============================================================
   Procedure 2 - Store Operating Contribution with Estimated COGS
   Decision: After preferred-supplier cost and recorded operating
   expenses, which store/month produced the strongest contribution?

   Limitation: supplier cost is modeled. This is a decision-support
   contribution proxy, not audited accounting profit.
   Metabase: combo chart of revenue, estimated COGS, expenses, and
   contribution proxy.
   ============================================================ */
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
        COALESCE(ms.estimated_cogs, 0) AS estimated_cogs,
        COALESCE(me.operating_expenses, 0) AS operating_expenses
    FROM monthly_sales ms
    FULL OUTER JOIN monthly_expenses me
      ON me.store_id = ms.store_id
     AND me.performance_month = ms.performance_month
)
SELECT
    s.store_name,
    c.performance_month,
    c.transaction_count,
    ROUND(c.net_sales_ex_tax, 2) AS net_sales_ex_tax,
    ROUND(c.estimated_cogs, 2) AS estimated_cogs,
    ROUND(c.operating_expenses, 2) AS operating_expenses,
    ROUND(
        c.net_sales_ex_tax - c.estimated_cogs - c.operating_expenses,
        2
    ) AS operating_contribution_proxy,
    ROUND(
        100.0 * (c.net_sales_ex_tax - c.estimated_cogs)
        / NULLIF(c.net_sales_ex_tax, 0),
        2
    ) AS estimated_gross_margin_pct,
    DENSE_RANK() OVER (
        PARTITION BY c.performance_month
        ORDER BY c.net_sales_ex_tax - c.estimated_cogs - c.operating_expenses DESC
    ) AS monthly_contribution_rank
FROM combined c
JOIN stores s ON s.store_id = c.store_id
ORDER BY c.performance_month, monthly_contribution_rank;


/* ============================================================
   Procedure 3 - RFM Customer Segmentation
   Decision: Which customers are champions, loyal, at risk, new, or
   occasional and should receive different retention campaigns?
   Metabase: segment bar chart plus a drill-through customer table.
   ============================================================ */
WITH parameters AS (
    SELECT MAX(transaction_time)::date + 1 AS analysis_date
    FROM sales_transactions
),
customer_metrics AS (
    SELECT
        c.customer_id,
        c.first_name,
        c.last_name,
        c.email,
        la.tier AS loyalty_tier,
        p.analysis_date - MAX(st.transaction_time)::date AS recency_days,
        COUNT(st.sales_transaction_id) AS purchase_frequency,
        SUM(st.subtotal_amount - st.discount_amount) AS monetary_value_ex_tax
    FROM customers c
    CROSS JOIN parameters p
    JOIN sales_transactions st ON st.customer_id = c.customer_id
    LEFT JOIN loyalty_accounts la ON la.customer_id = c.customer_id
    GROUP BY
        c.customer_id, c.first_name, c.last_name, c.email,
        la.tier, p.analysis_date
),
scores AS (
    SELECT
        cm.*,
        6 - NTILE(5) OVER (ORDER BY recency_days ASC) AS recency_score,
        NTILE(5) OVER (ORDER BY purchase_frequency ASC) AS frequency_score,
        NTILE(5) OVER (ORDER BY monetary_value_ex_tax ASC) AS monetary_score
    FROM customer_metrics cm
)
SELECT
    customer_id,
    first_name,
    last_name,
    email,
    loyalty_tier,
    recency_days,
    purchase_frequency,
    ROUND(monetary_value_ex_tax, 2) AS monetary_value_ex_tax,
    recency_score,
    frequency_score,
    monetary_score,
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
ORDER BY monetary_value_ex_tax DESC, purchase_frequency DESC;


/* ============================================================
   Procedure 4 - Frequently Bought-Together Product Pairs
   Decision: Which pairs support bundles, adjacency, and cross-sell?
   Lift above 1 indicates co-occurrence beyond independent chance.
   Metabase: ranked table; filter to lift > 1.
   ============================================================ */
WITH totals AS (
    SELECT COUNT(*)::numeric AS transaction_count
    FROM sales_transactions
),
product_counts AS (
    SELECT
        product_id,
        COUNT(DISTINCT sales_transaction_id)::numeric AS product_transaction_count
    FROM sales_details
    GROUP BY product_id
),
pairs AS (
    SELECT
        a.product_id AS product_id_1,
        b.product_id AS product_id_2,
        COUNT(DISTINCT a.sales_transaction_id)::numeric AS pair_count
    FROM sales_details a
    JOIN sales_details b
      ON b.sales_transaction_id = a.sales_transaction_id
     AND b.product_id > a.product_id
    GROUP BY a.product_id, b.product_id
    HAVING COUNT(DISTINCT a.sales_transaction_id) >= 20
)
SELECT
    p1.product_name AS product_1,
    p2.product_name AS product_2,
    pairs.pair_count::integer AS pair_transaction_count,
    ROUND(100.0 * pairs.pair_count / NULLIF(t.transaction_count, 0), 2)
        AS support_pct,
    ROUND(100.0 * pairs.pair_count / NULLIF(pc1.product_transaction_count, 0), 2)
        AS confidence_1_to_2_pct,
    ROUND(
        (pairs.pair_count / NULLIF(t.transaction_count, 0))
        / NULLIF(
            (pc1.product_transaction_count / NULLIF(t.transaction_count, 0))
            * (pc2.product_transaction_count / NULLIF(t.transaction_count, 0)),
            0
        ),
        2
    ) AS lift_ratio
FROM pairs
JOIN product_counts pc1 ON pc1.product_id = pairs.product_id_1
JOIN product_counts pc2 ON pc2.product_id = pairs.product_id_2
JOIN products p1 ON p1.product_id = pairs.product_id_1
JOIN products p2 ON p2.product_id = pairs.product_id_2
CROSS JOIN totals t
ORDER BY lift_ratio DESC, pair_transaction_count DESC;


/* ============================================================
   Procedure 5 - Promotion-Window Basket Comparison
   Decision: During each promotion window, how did promoted baskets
   compare with non-promoted baskets in the same period?
   This is descriptive, not a causal experiment.
   Metabase: grouped bars for average basket and transaction count.
   ============================================================ */
WITH comparison AS (
    SELECT
        p.promotion_id,
        p.promotion_name,
        p.start_date,
        p.end_date,
        p.discount_type,
        p.discount_value,
        COUNT(st.sales_transaction_id) FILTER (
            WHERE st.promotion_id = p.promotion_id
        ) AS promoted_transactions,
        COUNT(st.sales_transaction_id) FILTER (
            WHERE st.promotion_id IS NULL
        ) AS non_promoted_transactions,
        AVG(st.subtotal_amount) FILTER (
            WHERE st.promotion_id = p.promotion_id
        ) AS promoted_average_gross_basket,
        AVG(st.subtotal_amount) FILTER (
            WHERE st.promotion_id IS NULL
        ) AS non_promoted_average_gross_basket,
        AVG(st.subtotal_amount - st.discount_amount) FILTER (
            WHERE st.promotion_id = p.promotion_id
        ) AS promoted_average_net_basket,
        SUM(st.discount_amount) FILTER (
            WHERE st.promotion_id = p.promotion_id
        ) AS total_discount_cost
    FROM promotions p
    LEFT JOIN sales_transactions st
      ON st.transaction_time::date BETWEEN p.start_date AND p.end_date
    GROUP BY
        p.promotion_id, p.promotion_name, p.start_date, p.end_date,
        p.discount_type, p.discount_value
)
SELECT
    promotion_name,
    start_date,
    end_date,
    discount_type,
    discount_value,
    promoted_transactions,
    non_promoted_transactions,
    ROUND(promoted_average_gross_basket, 2) AS promoted_average_gross_basket,
    ROUND(non_promoted_average_gross_basket, 2) AS non_promoted_average_gross_basket,
    ROUND(promoted_average_net_basket, 2) AS promoted_average_net_basket,
    ROUND(
        100.0 * (
            promoted_average_gross_basket - non_promoted_average_gross_basket
        ) / NULLIF(non_promoted_average_gross_basket, 0),
        2
    ) AS descriptive_gross_basket_lift_pct,
    ROUND(total_discount_cost, 2) AS total_discount_cost
FROM comparison
ORDER BY start_date, promotion_name;


/* ============================================================
   Procedure 6 - Category Revenue and Estimated Gross Margin
   Decision: Which product categories combine strong demand with an
   attractive estimated margin using preferred-supplier cost?
   Metabase: bubble chart; revenue, margin %, and units sold.
   ============================================================ */
SELECT
    s.store_name,
    c.category_name,
    SUM(sd.quantity) AS units_sold,
    ROUND(SUM(sd.quantity * sd.unit_price), 2) AS gross_item_sales,
    ROUND(SUM(sd.quantity * sp.supplier_price), 2) AS estimated_cogs,
    ROUND(
        SUM(sd.quantity * (sd.unit_price - sp.supplier_price)),
        2
    ) AS estimated_gross_margin,
    ROUND(
        100.0 * SUM(sd.quantity * (sd.unit_price - sp.supplier_price))
        / NULLIF(SUM(sd.quantity * sd.unit_price), 0),
        2
    ) AS estimated_margin_pct,
    DENSE_RANK() OVER (
        PARTITION BY s.store_id
        ORDER BY SUM(sd.quantity * (sd.unit_price - sp.supplier_price)) DESC
    ) AS margin_rank_within_store
FROM sales_details sd
JOIN sales_transactions st
  ON st.sales_transaction_id = sd.sales_transaction_id
JOIN stores s ON s.store_id = st.store_id
JOIN products p ON p.product_id = sd.product_id
JOIN categories c ON c.category_id = p.category_id
JOIN supplier_products sp
  ON sp.product_id = p.product_id
 AND sp.is_preferred_supplier = TRUE
GROUP BY s.store_id, s.store_name, c.category_id, c.category_name
ORDER BY s.store_name, margin_rank_within_store;


/* ============================================================
   Procedure 7 - Demand-Aware Replenishment Priority
   Decision: Which products should each open store order first when
   stock, reorder threshold, historical demand, lead time, and MOQ are
   considered together?

   Historical 2014-2015 monthly demand is used as a modeled planning
   baseline; it is not represented as live 2026 demand.
   Metabase: exception table filtered to suggested_order_quantity > 0.
   ============================================================ */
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
        sp.minimum_order_quantity,
        sp.supplier_price
    FROM supplier_products sp
    WHERE sp.is_preferred_supplier = TRUE
),
calculated AS (
    SELECT
        s.store_name,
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
        ) AS raw_replenishment_need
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
    store_name,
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
        WHEN raw_replenishment_need = 0 THEN 0
        ELSE CEIL(raw_replenishment_need / minimum_order_quantity::numeric)
             * minimum_order_quantity
    END AS suggested_order_quantity
FROM calculated
WHERE raw_replenishment_need > 0
ORDER BY estimated_days_of_cover NULLS FIRST, raw_replenishment_need DESC;


/* ============================================================
   Procedure 8 - Supplier Delivery Scorecard
   Decision: Which suppliers are reliable on timeliness, acceptance,
   and ordered-unit fulfillment?
   Metabase: supplier scorecard/table with conditional formatting.
   ============================================================ */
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
supplier_results AS (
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
    s.supplier_name,
    sr.delivered_lines,
    sr.on_time_lines,
    ROUND(100.0 * sr.on_time_lines / NULLIF(sr.delivered_lines, 0), 2)
        AS on_time_rate_pct,
    sr.ordered_units,
    sr.accepted_units,
    ROUND(100.0 * sr.accepted_units / NULLIF(sr.ordered_units, 0), 2)
        AS accepted_fill_rate_pct,
    sr.rejected_units,
    DENSE_RANK() OVER (
        ORDER BY
            (sr.on_time_lines::numeric / NULLIF(sr.delivered_lines, 0)) DESC,
            (sr.accepted_units::numeric / NULLIF(sr.ordered_units, 0)) DESC
    ) AS supplier_performance_rank
FROM supplier_results sr
JOIN suppliers s ON s.supplier_id = sr.supplier_id
WHERE sr.delivered_lines > 0
ORDER BY supplier_performance_rank, s.supplier_name;


/* ============================================================
   Procedure 9 - Near-Term Expiration Exposure
   Decision: Which active batches should be discounted, relocated,
   or prioritized for sale to reduce waste?
   Metabase: table plus value-at-risk KPI.
   ============================================================ */
SELECT
    s.store_name,
    c.category_name,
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
WHERE er.record_status = 'ACTIVE'
  AND er.expiration_date <= DATE '2026-08-28'
ORDER BY er.expiration_date, retail_value_at_risk DESC;


/* ============================================================
   Procedure 10 - Workforce Distribution and Modeled Attrition Rate
   Decision: Where are staffing concentration and termination rates
   highest by store and department?

   Limitation: 1,470 records are IBM-HR-derived modeled records used
   for schema and analytical stress testing, not real ABC headcount.
   Metabase: heatmap of attrition rate by store and department.
   ============================================================ */
WITH workforce AS (
    SELECT
        s.store_id,
        s.store_name,
        d.department_id,
        d.department_name,
        COUNT(*) AS total_employees,
        COUNT(*) FILTER (WHERE e.employment_status = 'ACTIVE') AS active_employees,
        COUNT(*) FILTER (WHERE e.employment_status = 'TERMINATED')
            AS terminated_employees
    FROM employees e
    JOIN stores s ON s.store_id = e.store_id
    JOIN departments d ON d.department_id = e.department_id
    GROUP BY s.store_id, s.store_name, d.department_id, d.department_name
)
SELECT
    store_name,
    department_name,
    total_employees,
    active_employees,
    terminated_employees,
    ROUND(100.0 * terminated_employees / NULLIF(total_employees, 0), 2)
        AS modeled_attrition_rate_pct,
    DENSE_RANK() OVER (
        PARTITION BY store_id
        ORDER BY
            terminated_employees::numeric / NULLIF(total_employees, 0) DESC
    ) AS attrition_rank_within_store
FROM workforce
ORDER BY store_name, attrition_rank_within_store, department_name;


/* ============================================================
   Procedure 11 - Attendance Reliability and Payroll Utilization
   Decision: Which stores have lateness/no-show problems, and what
   labor cost was associated with worked hours in the pay period?
   Metabase: KPI cards and store comparison bars.
   ============================================================ */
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
    )
        AS gross_pay_per_worked_hour
FROM shift_metrics sm
JOIN stores s ON s.store_id = sm.store_id
LEFT JOIN payroll_metrics pm ON pm.store_id = sm.store_id
ORDER BY no_show_rate_pct DESC, late_rate_pct DESC;


/* ============================================================
   Procedure 12 - Brooklyn Opening Readiness
   Decision: Are the three planned stores supported by active staff,
   future schedules, supplier orders, and product coverage before
   their opening dates?
   Metabase: one row/card per planned store with readiness indicators.
   ============================================================ */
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
  AND s.opened_date > DATE '2026-08-14'
ORDER BY s.opened_date;
