SET search_path TO abc_foodmart;

SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT source_employee_id) AS distinct_source_ids,
    COUNT(DISTINCT email) AS distinct_emails,
    COUNT(*) FILTER (WHERE first_name IS NULL OR last_name IS NULL) AS missing_names,
    COUNT(*) FILTER (WHERE email IS NULL) AS missing_emails
FROM stg_employees_raw;



SELECT
    source_department,
    source_position,
    COUNT(*) AS employee_count
FROM abc_foodmart.stg_employees_raw
GROUP BY source_department, source_position
ORDER BY source_department, employee_count DESC;


----Clean

SET search_path TO abc_foodmart;

WITH ranked_emails AS (
    SELECT
        source_employee_id,
        LOWER(TRIM(email)) AS normalized_email,
        ROW_NUMBER() OVER (
            PARTITION BY LOWER(TRIM(email))
            ORDER BY source_employee_id
        ) AS email_rank
    FROM stg_employees_raw
)
UPDATE stg_employees_raw AS s
SET email =
    CASE
        WHEN r.email_rank = 1 THEN r.normalized_email
        ELSE
            SPLIT_PART(r.normalized_email, '@', 1)
            || '+' || s.source_employee_id::TEXT
            || '@' || SPLIT_PART(r.normalized_email, '@', 2)
    END
FROM ranked_emails AS r
WHERE s.source_employee_id = r.source_employee_id;


SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT source_employee_id) AS distinct_source_ids,
    COUNT(DISTINCT email) AS distinct_emails,
    COUNT(*) FILTER (WHERE email IS NULL OR TRIM(email) = '') AS missing_emails,
    COUNT(*) FILTER (WHERE email NOT LIKE '%@%') AS invalid_email_format
FROM abc_foodmart.stg_employees_raw;



SELECT
    email,
    COUNT(*) AS duplicate_count
FROM abc_foodmart.stg_employees_raw
GROUP BY email
HAVING COUNT(*) > 1;



----Transform

SET search_path TO abc_foodmart;

WITH employee_mapping AS (
    SELECT
        source_employee_id,
        source_department,
        source_position,

        CASE
            WHEN source_position = 'Manager'
                THEN 'Store Management'

            WHEN source_position IN (
                'Sales Executive',
                'Sales Representative'
            )
                THEN 'Cashier and Customer Service'

            WHEN source_position IN (
                'Research Scientist',
                'Laboratory Technician'
            )
                THEN 'Grocery and Stocking'

            WHEN source_position IN (
                'Manufacturing Director',
                'Research Director'
            )
                THEN 'Purchasing and Inventory'

            WHEN source_position = 'Healthcare Representative'
                THEN 'Fresh Foods'

            WHEN source_position = 'Human Resources'
                THEN 'Finance and Administration'

            ELSE 'Finance and Administration'
        END AS target_department,

        CASE
            WHEN source_position = 'Manager'
                THEN 'Assistant Store Manager'

            WHEN source_position = 'Sales Executive'
                THEN 'Customer Service Associate'

            WHEN source_position = 'Sales Representative'
                THEN 'Cashier'

            WHEN source_position IN (
                'Research Scientist',
                'Laboratory Technician'
            )
                THEN 'Stock Associate'

            WHEN source_position IN (
                'Manufacturing Director',
                'Research Director'
            )
                THEN 'Inventory Coordinator'

            WHEN source_position = 'Healthcare Representative'
                THEN 'Fresh Foods Associate'

            WHEN source_position = 'Human Resources'
                THEN 'Administrative Coordinator'

            ELSE 'Administrative Coordinator'
        END AS target_position

    FROM stg_employees_raw
)

SELECT
    source_department,
    source_position,
    target_department,
    target_position,
    COUNT(*) AS employee_count
FROM employee_mapping
GROUP BY
    source_department,
    source_position,
    target_department,
    target_position
ORDER BY
    target_department,
    target_position;



----Insert to employees

SET search_path TO abc_foodmart;

BEGIN;

WITH ranked_source AS (
    SELECT
        s.*,

        CASE
            WHEN source_position = 'Manager' THEN
                ROW_NUMBER() OVER (
                    PARTITION BY source_position
                    ORDER BY
                        CASE
                            WHEN LOWER(TRIM(attrition)) = 'no' THEN 0
                            ELSE 1
                        END,
                        source_employee_id
                )
        END AS manager_rank

    FROM stg_employees_raw AS s
),

mapped_source AS (
    SELECT
        r.*,

        CASE
            -- First five active managers are assigned one per store.
            WHEN source_position = 'Manager'
                 AND manager_rank <= 5
                THEN manager_rank::INTEGER

            -- Terminated employees belong only to established Queens stores.
            WHEN LOWER(TRIM(attrition)) = 'yes'
                THEN 1 + MOD(source_employee_id - 1, 2)

            -- Active employees are distributed across all five stores.
            ELSE 1 + MOD(source_employee_id - 1, 5)
        END AS target_store_id,

        CASE
            WHEN source_position = 'Manager'
                THEN 'Store Management'

            WHEN source_position IN (
                'Sales Executive',
                'Sales Representative'
            )
                THEN 'Cashier and Customer Service'

            WHEN source_position IN (
                'Research Scientist',
                'Laboratory Technician'
            )
                THEN 'Grocery and Stocking'

            WHEN source_position IN (
                'Manufacturing Director',
                'Research Director'
            )
                THEN 'Purchasing and Inventory'

            WHEN source_position = 'Healthcare Representative'
                THEN 'Fresh Foods'

            WHEN source_position = 'Human Resources'
                THEN 'Finance and Administration'

            ELSE 'Finance and Administration'
        END AS target_department_name,

        CASE
            WHEN source_position = 'Manager'
                 AND manager_rank <= 5
                THEN 'Store Manager'

            WHEN source_position = 'Manager'
                THEN 'Assistant Store Manager'

            WHEN source_position = 'Sales Executive'
                THEN 'Customer Service Associate'

            WHEN source_position = 'Sales Representative'
                THEN 'Cashier'

            WHEN source_position IN (
                'Research Scientist',
                'Laboratory Technician'
            )
                THEN 'Stock Associate'

            WHEN source_position IN (
                'Manufacturing Director',
                'Research Director'
            )
                THEN 'Inventory Coordinator'

            WHEN source_position = 'Healthcare Representative'
                THEN 'Fresh Foods Associate'

            WHEN source_position = 'Human Resources'
                THEN 'Administrative Coordinator'

            ELSE 'Administrative Coordinator'
        END AS target_position_name

    FROM ranked_source AS r
),

prepared_employees AS (
    SELECT
        m.*,
        st.opened_date,

        CASE
            -- Established Queens stores receive historical hire dates.
            WHEN m.target_store_id IN (1, 2) THEN
                GREATEST(
                    st.opened_date,
                    DATE '2010-01-01'
                    + MOD(m.source_employee_id * 37, 3650)
                )

            -- Planned Brooklyn staff are onboarded 1–60 days before opening.
            ELSE
                (
                    st.opened_date
                    - (
                        (MOD(m.source_employee_id, 60) + 1)
                        * INTERVAL '1 day'
                    )
                )::DATE
        END AS derived_hire_date

    FROM mapped_source AS m
    JOIN stores AS st
        ON st.store_id = m.target_store_id
)

INSERT INTO employees (
    store_id,
    department_id,
    position_id,
    manager_id,
    first_name,
    last_name,
    email,
    phone,
    hire_date,
    termination_date,
    employment_status
)

SELECT
    pe.target_store_id,
    d.department_id,
    p.position_id,
    NULL AS manager_id,
    TRIM(pe.first_name),
    TRIM(pe.last_name),
    LOWER(TRIM(pe.email)),
    NULL AS phone,
    pe.derived_hire_date,

    CASE
        WHEN LOWER(TRIM(pe.attrition)) = 'yes' THEN
            LEAST(
                DATE '2025-12-31',
                pe.derived_hire_date
                + (
                    180 + MOD(pe.source_employee_id * 17, 1825)
                )
            )
        ELSE NULL
    END AS termination_date,

    CASE
        WHEN LOWER(TRIM(pe.attrition)) = 'yes'
            THEN 'TERMINATED'
        ELSE 'ACTIVE'
    END AS employment_status

FROM prepared_employees AS pe

JOIN departments AS d
    ON d.department_name = pe.target_department_name

JOIN positions AS p
    ON p.position_name = pe.target_position_name

ORDER BY pe.source_employee_id;

COMMIT;
-------- Verification

SELECT
    COUNT(*) AS total_employees,
    COUNT(DISTINCT email) AS distinct_emails,
    COUNT(*) FILTER (
        WHERE employment_status = 'ACTIVE'
    ) AS active_employees,
    COUNT(*) FILTER (
        WHERE employment_status = 'TERMINATED'
    ) AS terminated_employees,
    COUNT(*) FILTER (
        WHERE manager_id IS NULL
    ) AS employees_without_manager
FROM abc_foodmart.employees;


---- 
SELECT
    st.store_name,
    d.department_name,
    p.position_name,
    e.employment_status,
    COUNT(*) AS employee_count
FROM abc_foodmart.employees AS e
JOIN abc_foodmart.stores AS st
    ON st.store_id = e.store_id
JOIN abc_foodmart.departments AS d
    ON d.department_id = e.department_id
JOIN abc_foodmart.positions AS p
    ON p.position_id = e.position_id
GROUP BY
    st.store_name,
    d.department_name,
    p.position_name,
    e.employment_status
ORDER BY
    st.store_name,
    d.department_name,
    p.position_name,
    e.employment_status;


--- verify Store Managers
SELECT
    st.store_id,
    st.store_name,
    COUNT(e.employee_id) AS store_manager_count,
    MIN(e.employee_id) AS manager_employee_id
FROM abc_foodmart.stores AS st
LEFT JOIN abc_foodmart.employees AS e
    ON e.store_id = st.store_id
LEFT JOIN abc_foodmart.positions AS p
    ON e.position_id = p.position_id
   AND p.position_name = 'Store Manager'
WHERE p.position_name = 'Store Manager'
GROUP BY
    st.store_id,
    st.store_name
ORDER BY
    st.store_id;


---Managers Record
INSERT INTO abc_foodmart.store_managers (
    store_id,
    employee_id,
    start_date,
    end_date
)
SELECT
    e.store_id,
    e.employee_id,
    e.hire_date,
    NULL AS end_date
FROM abc_foodmart.employees AS e
JOIN abc_foodmart.positions AS p
    ON e.position_id = p.position_id
WHERE p.position_name = 'Store Manager'
  AND e.employment_status = 'ACTIVE'
ON CONFLICT DO NOTHING;



---Set manager_id to employees
WITH active_store_managers AS (
    SELECT
        e.store_id,
        e.employee_id AS manager_employee_id
    FROM abc_foodmart.employees AS e
    JOIN abc_foodmart.positions AS p
        ON e.position_id = p.position_id
    WHERE p.position_name = 'Store Manager'
      AND e.employment_status = 'ACTIVE'
)
UPDATE abc_foodmart.employees AS e
SET manager_id = asm.manager_employee_id
FROM active_store_managers AS asm
WHERE e.store_id = asm.store_id
  AND e.employee_id <> asm.manager_employee_id;

--- Verification
SELECT
    COUNT(*) AS total_employees,
    COUNT(*) FILTER (
        WHERE manager_id IS NOT NULL
    ) AS employees_with_manager,
    COUNT(*) FILTER (
        WHERE manager_id IS NULL
    ) AS employees_without_manager
FROM abc_foodmart.employees;


SELECT
    st.store_name,
    e.employee_id,
    e.first_name,
    e.last_name,
    sm.start_date,
    sm.end_date
FROM abc_foodmart.store_managers AS sm
JOIN abc_foodmart.stores AS st
    ON sm.store_id = st.store_id
JOIN abc_foodmart.employees AS e
    ON sm.employee_id = e.employee_id
ORDER BY st.store_id;