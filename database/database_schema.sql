/* ============================================================
   ABC Foodmart — Final Integrated Database Schema
   Team: Yuehan Wu (yw4638), Tong Li (tl3505), Meixuan Li (ml5300)
   PostgreSQL

   Merged from each member's individually-tested module script.
   Changes made during integration:
     - All three modules now live in one shared schema (abc_foodmart)
       instead of each member's own schema.
     - Each member's placeholder/stub tables (stores, employees,
       products) used only for independent testing have been
       removed; the one real table owned by the responsible
       module is used everywhere.
     - Modules are kept together as originally written. The two
       foreign keys that cross module boundaries
       (sales_transactions.employee_id, sales_details.product_id)
       are added at the end, in the INTEGRATION section, once all
       three modules' tables exist.
   ============================================================ */

DROP SCHEMA IF EXISTS abc_foodmart CASCADE;
CREATE SCHEMA abc_foodmart;
SET search_path TO abc_foodmart;


/* ============================================================
   MODULE 1: Sales, Customers & Stores
   Owner: Tong Li (tl3505)
   ============================================================ */

/* 1. Stores (canonical/full version for the whole project) */
CREATE TABLE stores (
    store_id INTEGER GENERATED ALWAYS AS IDENTITY,
    store_name VARCHAR(100) NOT NULL,
    borough VARCHAR(50) NOT NULL,
    street_address VARCHAR(255) NOT NULL,
    city VARCHAR(100) NOT NULL DEFAULT 'New York',
    state VARCHAR(2) NOT NULL DEFAULT 'NY',
    postal_code VARCHAR(10),
    phone VARCHAR(30),
    opened_date DATE NOT NULL,

    CONSTRAINT pk_stores
        PRIMARY KEY (store_id),

    CONSTRAINT uq_stores_name
        UNIQUE (store_name),

    CONSTRAINT chk_stores_borough
        CHECK (borough IN ('Queens', 'Brooklyn'))
);

/* 2. Customers */
CREATE TABLE customers (
    customer_id INTEGER GENERATED ALWAYS AS IDENTITY,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    email VARCHAR(255),
    phone VARCHAR(30),
    signup_date DATE NOT NULL DEFAULT CURRENT_DATE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT pk_customers
        PRIMARY KEY (customer_id),

    CONSTRAINT uq_customers_email
        UNIQUE (email)
);

/* 3. Loyalty Accounts */
CREATE TABLE loyalty_accounts (
    loyalty_account_id INTEGER GENERATED ALWAYS AS IDENTITY,
    customer_id INTEGER NOT NULL,
    points_balance INTEGER NOT NULL DEFAULT 0,
    tier VARCHAR(20) NOT NULL DEFAULT 'BRONZE',
    enrolled_date DATE NOT NULL DEFAULT CURRENT_DATE,

    CONSTRAINT pk_loyalty_accounts
        PRIMARY KEY (loyalty_account_id),

    CONSTRAINT uq_loyalty_accounts_customer
        UNIQUE (customer_id),

    CONSTRAINT fk_loyalty_accounts_customer
        FOREIGN KEY (customer_id)
        REFERENCES customers(customer_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_loyalty_accounts_points
        CHECK (points_balance >= 0),

    CONSTRAINT chk_loyalty_accounts_tier
        CHECK (tier IN ('BRONZE', 'SILVER', 'GOLD'))
);

/* 4. Promotions */
CREATE TABLE promotions (
    promotion_id INTEGER GENERATED ALWAYS AS IDENTITY,
    promotion_name VARCHAR(150) NOT NULL,
    description TEXT,
    discount_type VARCHAR(20) NOT NULL,
    discount_value NUMERIC(10,2) NOT NULL,
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,

    CONSTRAINT pk_promotions
        PRIMARY KEY (promotion_id),

    CONSTRAINT chk_promotions_dates
        CHECK (end_date >= start_date),

    CONSTRAINT chk_promotions_discount_type
        CHECK (discount_type IN ('PERCENTAGE', 'FIXED_AMOUNT')),

    CONSTRAINT chk_promotions_discount_value
        CHECK (discount_value > 0)
);

/* 5. Sales Transactions
   NOTE: employee_id is populated here but its FK constraint to
   employees is added later, in the INTEGRATION section, since
   the employees table belongs to Module 3 and doesn't exist yet. */
CREATE TABLE sales_transactions (
    sales_transaction_id INTEGER GENERATED ALWAYS AS IDENTITY,
    store_id INTEGER NOT NULL,
    customer_id INTEGER,
    employee_id INTEGER NOT NULL,
    promotion_id INTEGER,
    transaction_time TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    subtotal_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
    discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
    tax_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
    total_amount NUMERIC(12,2) NOT NULL DEFAULT 0,

    CONSTRAINT pk_sales_transactions
        PRIMARY KEY (sales_transaction_id),

    CONSTRAINT fk_sales_transactions_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT fk_sales_transactions_customer
        FOREIGN KEY (customer_id)
        REFERENCES customers(customer_id)
        ON UPDATE CASCADE
        ON DELETE SET NULL,

    CONSTRAINT fk_sales_transactions_promotion
        FOREIGN KEY (promotion_id)
        REFERENCES promotions(promotion_id)
        ON UPDATE CASCADE
        ON DELETE SET NULL,

    CONSTRAINT chk_sales_transactions_amounts
        CHECK (
            subtotal_amount >= 0
            AND discount_amount >= 0
            AND tax_amount >= 0
            AND total_amount >= 0
        )
);

/* 6. Sales Details
   NOTE: product_id's FK to products is added in INTEGRATION
   below, since products belongs to Module 2. */
CREATE TABLE sales_details (
    sales_detail_id INTEGER GENERATED ALWAYS AS IDENTITY,
    sales_transaction_id INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    quantity INTEGER NOT NULL,
    unit_price NUMERIC(10,2) NOT NULL,

    CONSTRAINT pk_sales_details
        PRIMARY KEY (sales_detail_id),

    CONSTRAINT fk_sales_details_transaction
        FOREIGN KEY (sales_transaction_id)
        REFERENCES sales_transactions(sales_transaction_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_sales_details_quantity
        CHECK (quantity > 0),

    CONSTRAINT chk_sales_details_unit_price
        CHECK (unit_price >= 0)
);

/* 7. Payments */
CREATE TABLE payments (
    payment_id INTEGER GENERATED ALWAYS AS IDENTITY,
    sales_transaction_id INTEGER NOT NULL,
    payment_method VARCHAR(20) NOT NULL,
    amount NUMERIC(12,2) NOT NULL,
    payment_time TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_payments
        PRIMARY KEY (payment_id),

    CONSTRAINT fk_payments_transaction
        FOREIGN KEY (sales_transaction_id)
        REFERENCES sales_transactions(sales_transaction_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_payments_method
        CHECK (payment_method IN ('CASH', 'CREDIT_CARD', 'DEBIT_CARD', 'MOBILE_PAYMENT', 'GIFT_CARD')),

    CONSTRAINT chk_payments_amount
        CHECK (amount >= 0)
);

/* 8. Store Expenses */
CREATE TABLE store_expenses (
    expense_id INTEGER GENERATED ALWAYS AS IDENTITY,
    store_id INTEGER NOT NULL,
    expense_type VARCHAR(30) NOT NULL,
    amount NUMERIC(12,2) NOT NULL,
    expense_date DATE NOT NULL,
    description TEXT,

    CONSTRAINT pk_store_expenses
        PRIMARY KEY (expense_id),

    CONSTRAINT fk_store_expenses_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_store_expenses_type
        CHECK (expense_type IN ('RENT', 'UTILITIES', 'LABOR', 'MAINTENANCE', 'MARKETING', 'OTHER')),

    CONSTRAINT chk_store_expenses_amount
        CHECK (amount >= 0)
);


/* ============================================================
   MODULE 2: Products, Suppliers & Inventory
   Owner: Yuehan Wu (yw4638)
   ============================================================ */

/* 9. Categories */
CREATE TABLE categories (
    category_id INTEGER GENERATED ALWAYS AS IDENTITY,
    category_name VARCHAR(100) NOT NULL,
    description TEXT,

    CONSTRAINT pk_categories
        PRIMARY KEY (category_id),

    CONSTRAINT uq_categories_name
        UNIQUE (category_name)
);

/* 10. Products */
CREATE TABLE products (
    product_id INTEGER GENERATED ALWAYS AS IDENTITY,
    category_id INTEGER NOT NULL,
    product_name VARCHAR(150) NOT NULL,
    brand VARCHAR(100),
    unit_size VARCHAR(50),
    unit_price NUMERIC(10,2) NOT NULL,
    reorder_level INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT pk_products
        PRIMARY KEY (product_id),

    CONSTRAINT uq_products_name_brand_size
        UNIQUE (product_name, brand, unit_size),

    CONSTRAINT fk_products_category
        FOREIGN KEY (category_id)
        REFERENCES categories(category_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT chk_products_unit_price
        CHECK (unit_price >= 0),

    CONSTRAINT chk_products_reorder_level
        CHECK (reorder_level >= 0)
);

/* 11. Suppliers */
CREATE TABLE suppliers (
    supplier_id INTEGER GENERATED ALWAYS AS IDENTITY,
    supplier_name VARCHAR(150) NOT NULL,
    contact_name VARCHAR(100),
    phone VARCHAR(30),
    email VARCHAR(255),
    street_address VARCHAR(255),
    city VARCHAR(100),
    state VARCHAR(50),
    postal_code VARCHAR(20),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT pk_suppliers
        PRIMARY KEY (supplier_id),

    CONSTRAINT uq_suppliers_name
        UNIQUE (supplier_name),

    CONSTRAINT uq_suppliers_email
        UNIQUE (email)
);

/* 12. Supplier Products */
CREATE TABLE supplier_products (
    supplier_id INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    supplier_product_code VARCHAR(100),
    supplier_price NUMERIC(10,2) NOT NULL,
    lead_time_days INTEGER NOT NULL DEFAULT 0,
    minimum_order_quantity INTEGER NOT NULL DEFAULT 1,
    is_preferred_supplier BOOLEAN NOT NULL DEFAULT FALSE,

    CONSTRAINT pk_supplier_products
        PRIMARY KEY (supplier_id, product_id),

    CONSTRAINT uq_supplier_product_code
        UNIQUE (supplier_id, supplier_product_code),

    CONSTRAINT fk_supplier_products_supplier
        FOREIGN KEY (supplier_id)
        REFERENCES suppliers(supplier_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT fk_supplier_products_product
        FOREIGN KEY (product_id)
        REFERENCES products(product_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_supplier_products_price
        CHECK (supplier_price >= 0),

    CONSTRAINT chk_supplier_products_lead_time
        CHECK (lead_time_days >= 0),

    CONSTRAINT chk_supplier_products_minimum_quantity
        CHECK (minimum_order_quantity > 0)
);

/* 13. Purchase Orders */
CREATE TABLE purchase_orders (
    purchase_order_id INTEGER GENERATED ALWAYS AS IDENTITY,
    supplier_id INTEGER NOT NULL,
    store_id INTEGER NOT NULL,
    order_date DATE NOT NULL DEFAULT CURRENT_DATE,
    expected_delivery_date DATE,
    order_status VARCHAR(25) NOT NULL DEFAULT 'PENDING',
    created_by VARCHAR(100),
    notes TEXT,

    CONSTRAINT pk_purchase_orders
        PRIMARY KEY (purchase_order_id),

    CONSTRAINT fk_purchase_orders_supplier
        FOREIGN KEY (supplier_id)
        REFERENCES suppliers(supplier_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT fk_purchase_orders_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT chk_purchase_orders_delivery_date
        CHECK (expected_delivery_date IS NULL OR expected_delivery_date >= order_date),

    CONSTRAINT chk_purchase_orders_status
        CHECK (order_status IN ('PENDING', 'APPROVED', 'SHIPPED', 'PARTIALLY_RECEIVED', 'RECEIVED', 'CANCELLED'))
);

/* 14. Purchase Order Details */
CREATE TABLE purchase_order_details (
    purchase_order_detail_id INTEGER GENERATED ALWAYS AS IDENTITY,
    purchase_order_id INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    quantity_ordered INTEGER NOT NULL,
    unit_cost NUMERIC(10,2) NOT NULL,

    CONSTRAINT pk_purchase_order_details
        PRIMARY KEY (purchase_order_detail_id),

    CONSTRAINT uq_purchase_order_product
        UNIQUE (purchase_order_id, product_id),

    CONSTRAINT fk_purchase_order_details_order
        FOREIGN KEY (purchase_order_id)
        REFERENCES purchase_orders(purchase_order_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT fk_purchase_order_details_product
        FOREIGN KEY (product_id)
        REFERENCES products(product_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT chk_purchase_order_details_quantity
        CHECK (quantity_ordered > 0),

    CONSTRAINT chk_purchase_order_details_unit_cost
        CHECK (unit_cost >= 0)
);

/* 15. Deliveries */
CREATE TABLE deliveries (
    delivery_id INTEGER GENERATED ALWAYS AS IDENTITY,
    purchase_order_detail_id INTEGER NOT NULL,
    delivery_date DATE NOT NULL,
    quantity_delivered INTEGER NOT NULL,
    delivery_status VARCHAR(20) NOT NULL DEFAULT 'ACCEPTED',
    received_by VARCHAR(100),
    notes TEXT,

    CONSTRAINT pk_deliveries
        PRIMARY KEY (delivery_id),

    CONSTRAINT fk_deliveries_order_detail
        FOREIGN KEY (purchase_order_detail_id)
        REFERENCES purchase_order_details(purchase_order_detail_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_deliveries_quantity
        CHECK (quantity_delivered > 0),

    CONSTRAINT chk_deliveries_status
        CHECK (delivery_status IN ('ACCEPTED', 'PARTIALLY_ACCEPTED', 'REJECTED'))
);

/* 16. Inventory */
CREATE TABLE inventory (
    inventory_id INTEGER GENERATED ALWAYS AS IDENTITY,
    store_id INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    quantity_in_stock INTEGER NOT NULL DEFAULT 0,
    shelf_location VARCHAR(50),
    last_updated TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_inventory
        PRIMARY KEY (inventory_id),

    CONSTRAINT uq_inventory_store_product
        UNIQUE (store_id, product_id),

    CONSTRAINT fk_inventory_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT fk_inventory_product
        FOREIGN KEY (product_id)
        REFERENCES products(product_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT chk_inventory_quantity
        CHECK (quantity_in_stock >= 0)
);

/* 17. Inventory Transactions */
CREATE TABLE inventory_transactions (
    inventory_transaction_id INTEGER GENERATED ALWAYS AS IDENTITY,
    inventory_id INTEGER NOT NULL,
    transaction_type VARCHAR(20) NOT NULL,
    quantity_change INTEGER NOT NULL,
    transaction_time TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    reference_type VARCHAR(30),
    reference_id INTEGER,
    notes TEXT,

    CONSTRAINT pk_inventory_transactions
        PRIMARY KEY (inventory_transaction_id),

    CONSTRAINT fk_inventory_transactions_inventory
        FOREIGN KEY (inventory_id)
        REFERENCES inventory(inventory_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_inventory_transactions_type
        CHECK (transaction_type IN ('PURCHASE_RECEIPT', 'SALE', 'RETURN', 'TRANSFER_IN', 'TRANSFER_OUT', 'WASTE', 'ADJUSTMENT')),

    CONSTRAINT chk_inventory_transactions_quantity
        CHECK (quantity_change <> 0),

    CONSTRAINT chk_inventory_transactions_reference
        CHECK (
            (reference_type IS NULL AND reference_id IS NULL)
            OR (reference_type IS NOT NULL AND reference_id IS NOT NULL)
        )
);

/* 18. Expiration Records */
CREATE TABLE expiration_records (
    expiration_record_id INTEGER GENERATED ALWAYS AS IDENTITY,
    inventory_id INTEGER NOT NULL,
    batch_number VARCHAR(100) NOT NULL,
    quantity_in_batch INTEGER NOT NULL,
    received_date DATE,
    expiration_date DATE NOT NULL,
    record_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',

    CONSTRAINT pk_expiration_records
        PRIMARY KEY (expiration_record_id),

    CONSTRAINT uq_expiration_inventory_batch
        UNIQUE (inventory_id, batch_number),

    CONSTRAINT fk_expiration_records_inventory
        FOREIGN KEY (inventory_id)
        REFERENCES inventory(inventory_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_expiration_records_quantity
        CHECK (quantity_in_batch >= 0),

    CONSTRAINT chk_expiration_records_dates
        CHECK (received_date IS NULL OR expiration_date >= received_date),

    CONSTRAINT chk_expiration_records_status
        CHECK (record_status IN ('ACTIVE', 'SOLD', 'EXPIRED', 'DISCARDED'))
);


/* ============================================================
   MODULE 3: Employees, Scheduling & System Integration
   Owner: Meixuan Li (ml5300)
   ============================================================ */

/* 19. Departments */
CREATE TABLE departments (
    department_id INTEGER GENERATED ALWAYS AS IDENTITY,
    department_name VARCHAR(100) NOT NULL,
    description TEXT,

    CONSTRAINT pk_departments
        PRIMARY KEY (department_id),

    CONSTRAINT uq_departments_name
        UNIQUE (department_name)
);

/* 20. Positions */
CREATE TABLE positions (
    position_id INTEGER GENERATED ALWAYS AS IDENTITY,
    position_name VARCHAR(100) NOT NULL,
    description TEXT,
    minimum_hourly_rate NUMERIC(10,2),
    maximum_hourly_rate NUMERIC(10,2),

    CONSTRAINT pk_positions
        PRIMARY KEY (position_id),

    CONSTRAINT uq_positions_name
        UNIQUE (position_name),

    CONSTRAINT chk_position_minimum_rate
        CHECK (minimum_hourly_rate IS NULL OR minimum_hourly_rate >= 0),

    CONSTRAINT chk_position_maximum_rate
        CHECK (maximum_hourly_rate IS NULL OR maximum_hourly_rate >= 0),

    CONSTRAINT chk_position_rate_range
        CHECK (
            minimum_hourly_rate IS NULL
            OR maximum_hourly_rate IS NULL
            OR maximum_hourly_rate >= minimum_hourly_rate
        )
);

/* 21. Employees */
CREATE TABLE employees (
    employee_id INTEGER GENERATED ALWAYS AS IDENTITY,
    store_id INTEGER NOT NULL,
    department_id INTEGER NOT NULL,
    position_id INTEGER NOT NULL,
    manager_id INTEGER,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    email VARCHAR(255) NOT NULL,
    phone VARCHAR(30),
    hire_date DATE NOT NULL,
    termination_date DATE,
    employment_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',

    CONSTRAINT pk_employees
        PRIMARY KEY (employee_id),

    CONSTRAINT uq_employees_email
        UNIQUE (email),

    CONSTRAINT fk_employees_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT fk_employees_department
        FOREIGN KEY (department_id)
        REFERENCES departments(department_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT fk_employees_position
        FOREIGN KEY (position_id)
        REFERENCES positions(position_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT fk_employees_manager
        FOREIGN KEY (manager_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE SET NULL,

    CONSTRAINT chk_employment_status
        CHECK (employment_status IN ('ACTIVE', 'ON_LEAVE', 'TERMINATED')),

    CONSTRAINT chk_employee_dates
        CHECK (termination_date IS NULL OR termination_date >= hire_date)
);

/* 22. Store Managers */
CREATE TABLE store_managers (
    store_id INTEGER NOT NULL,
    employee_id INTEGER NOT NULL,
    start_date DATE NOT NULL,
    end_date DATE,

    CONSTRAINT pk_store_managers
        PRIMARY KEY (store_id, employee_id, start_date),

    CONSTRAINT fk_store_managers_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT fk_store_managers_employee
        FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_store_manager_dates
        CHECK (end_date IS NULL OR end_date >= start_date)
);

/* 23. Employee Shifts */
CREATE TABLE employee_shifts (
    shift_id INTEGER GENERATED ALWAYS AS IDENTITY,
    employee_id INTEGER NOT NULL,
    store_id INTEGER NOT NULL,
    scheduled_start TIMESTAMP NOT NULL,
    scheduled_end TIMESTAMP NOT NULL,
    shift_status VARCHAR(20) NOT NULL DEFAULT 'SCHEDULED',

    CONSTRAINT pk_employee_shifts
        PRIMARY KEY (shift_id),

    CONSTRAINT fk_shifts_employee
        FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT fk_shifts_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT chk_shift_time
        CHECK (scheduled_end > scheduled_start),

    CONSTRAINT chk_shift_status
        CHECK (shift_status IN ('SCHEDULED', 'COMPLETED', 'CANCELLED', 'NO_SHOW'))
);

/* 24. Attendance */
CREATE TABLE attendance (
    attendance_id INTEGER GENERATED ALWAYS AS IDENTITY,
    shift_id INTEGER NOT NULL,
    clock_in TIMESTAMP,
    clock_out TIMESTAMP,
    attendance_status VARCHAR(20) NOT NULL DEFAULT 'PRESENT',
    notes TEXT,

    CONSTRAINT pk_attendance
        PRIMARY KEY (attendance_id),

    CONSTRAINT uq_attendance_shift
        UNIQUE (shift_id),

    CONSTRAINT fk_attendance_shift
        FOREIGN KEY (shift_id)
        REFERENCES employee_shifts(shift_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_attendance_time
        CHECK (clock_out IS NULL OR clock_in IS NULL OR clock_out >= clock_in),

    CONSTRAINT chk_attendance_status
        CHECK (attendance_status IN ('PRESENT', 'LATE', 'ABSENT', 'EXCUSED'))
);

/* 25. Time-Off Requests */
CREATE TABLE time_off_requests (
    time_off_id INTEGER GENERATED ALWAYS AS IDENTITY,
    employee_id INTEGER NOT NULL,
    request_type VARCHAR(30) NOT NULL,
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,
    request_status VARCHAR(20) NOT NULL DEFAULT 'PENDING',
    requested_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    approved_by INTEGER,
    notes TEXT,

    CONSTRAINT pk_time_off_requests
        PRIMARY KEY (time_off_id),

    CONSTRAINT fk_time_off_employee
        FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT fk_time_off_approver
        FOREIGN KEY (approved_by)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE SET NULL,

    CONSTRAINT chk_time_off_dates
        CHECK (end_date >= start_date),

    CONSTRAINT chk_time_off_type
        CHECK (request_type IN ('VACATION', 'SICK', 'PERSONAL', 'UNPAID', 'OTHER')),

    CONSTRAINT chk_time_off_status
        CHECK (request_status IN ('PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'))
);

/* 26. Payroll */
CREATE TABLE payroll (
    payroll_id INTEGER GENERATED ALWAYS AS IDENTITY,
    employee_id INTEGER NOT NULL,
    store_id INTEGER NOT NULL,
    pay_period_start DATE NOT NULL,
    pay_period_end DATE NOT NULL,
    regular_hours NUMERIC(7,2) NOT NULL DEFAULT 0,
    overtime_hours NUMERIC(7,2) NOT NULL DEFAULT 0,
    hourly_rate NUMERIC(10,2) NOT NULL,
    gross_pay NUMERIC(12,2) NOT NULL,
    payment_date DATE,

    CONSTRAINT pk_payroll
        PRIMARY KEY (payroll_id),

    CONSTRAINT uq_payroll_employee_period
        UNIQUE (employee_id, pay_period_start, pay_period_end),

    CONSTRAINT fk_payroll_employee
        FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT fk_payroll_store
        FOREIGN KEY (store_id)
        REFERENCES stores(store_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,

    CONSTRAINT chk_payroll_period
        CHECK (pay_period_end >= pay_period_start),

    CONSTRAINT chk_regular_hours
        CHECK (regular_hours >= 0),

    CONSTRAINT chk_overtime_hours
        CHECK (overtime_hours >= 0),

    CONSTRAINT chk_hourly_rate
        CHECK (hourly_rate >= 0),

    CONSTRAINT chk_gross_pay
        CHECK (gross_pay >= 0)
);

/* 27. Database Access */
CREATE TABLE database_access (
    access_id INTEGER GENERATED ALWAYS AS IDENTITY,
    employee_id INTEGER NOT NULL,
    username VARCHAR(100) NOT NULL,
    access_level VARCHAR(20) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    granted_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_database_access
        PRIMARY KEY (access_id),

    CONSTRAINT uq_database_access_employee
        UNIQUE (employee_id),

    CONSTRAINT uq_database_access_username
        UNIQUE (username),

    CONSTRAINT fk_database_access_employee
        FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,

    CONSTRAINT chk_database_access_level
        CHECK (access_level IN ('ANALYST', 'MANAGER', 'EXECUTIVE', 'ADMIN'))
);


/* ============================================================
   INTEGRATION
   Cross-module foreign keys, added now that every module's
   tables exist.
   ============================================================ */

ALTER TABLE sales_transactions
    ADD CONSTRAINT fk_sales_transactions_employee
        FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT;

ALTER TABLE sales_details
    ADD CONSTRAINT fk_sales_details_product
        FOREIGN KEY (product_id)
        REFERENCES products(product_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT;


/* ============================================================
   TRIGGER (Module 1)
   Keeps sales_transactions.subtotal_amount and total_amount in
   sync with its sales_details line items.
   ============================================================ */

CREATE OR REPLACE FUNCTION fn_update_sales_transaction_total()
RETURNS TRIGGER AS $$
DECLARE
    v_transaction_id INTEGER := COALESCE(NEW.sales_transaction_id, OLD.sales_transaction_id);
    v_subtotal NUMERIC(12,2);
BEGIN
    SELECT COALESCE(SUM(quantity * unit_price), 0)
    INTO v_subtotal
    FROM sales_details
    WHERE sales_transaction_id = v_transaction_id;

    UPDATE sales_transactions
    SET subtotal_amount = v_subtotal,
        total_amount = v_subtotal - discount_amount + tax_amount
    WHERE sales_transaction_id = v_transaction_id;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_update_sales_total
AFTER INSERT OR UPDATE OR DELETE ON sales_details
FOR EACH ROW
EXECUTE FUNCTION fn_update_sales_transaction_total();


/* ============================================================
   Verification
   ============================================================ */

SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'abc_foodmart'
ORDER BY table_name;
