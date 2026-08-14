# ABC Foodmart Database Project

This repository contains the final integrated PostgreSQL database work for the APAN 5310 Group 5 project. It includes the 27-table schema, three ETL modules, full-system validation, twelve analytical procedures, and the SQL views used by Metabase.

ABC Foodmart is a fictional grocery retailer with two established Queens stores and three planned Brooklyn stores. Public datasets are transformed and supplemented with clearly labeled rule-based operational records so the complete database design can be tested.

## Repository structure

```text
database/
  database_schema.sql
  01_seed_reference_and_stage_hr.sql
  02_load_employee_master.sql
  integration_validation.sql
  metabase_setup.sql
etl/
  etl_sales_customers.py
  etl_hr_operations.py
  etl_supply_chain.py
analytics/
  analytical_procedures.sql
  run_analytics.py
  outputs/
data/
  Groceries_dataset.csv
  employees.csv
  schedules.csv
  attendance.csv
  timeoff.csv
  nyc_good_food_purchasing.csv
```

## Final analytical procedures

1. Monthly Store Sales and Month-over-Month Growth
2. Store Operating Contribution with Estimated COGS
3. RFM Customer Segmentation
4. Frequently Bought-Together Product Pairs
5. Promotion-Window Basket Comparison
6. Category Revenue and Estimated Gross Margin
7. Demand-Aware Replenishment Priority
8. Supplier Delivery Scorecard
9. Near-Term Expiration Exposure
10. Workforce Distribution and Modeled Attrition Rate
11. Attendance Reliability and Payroll Utilization
12. Brooklyn Opening Readiness

## Product duplicate validation

The final sales ETL builds the product master from the unique grocery item names in the source data. The final run produced 157 product rows. The ETL then compares total product rows with distinct product IDs and stops if any duplicate product ID is found. The PostgreSQL schema also enforces `product_id` as the primary key.

## Recommended run order

1. Create a PostgreSQL database named `abc_foodmart_final`.
2. Run `database/database_schema.sql`.
3. Run `database/01_seed_reference_and_stage_hr.sql`.
4. Import `data/employees.csv` into `abc_foodmart.stg_employees_raw`, matching the staging-table column order.
5. Run `database/02_load_employee_master.sql`.
6. Install the Python packages with `pip install -r requirements.txt`.
7. Run `python etl/etl_sales_customers.py`.
8. Run `python etl/etl_hr_operations.py`.
9. Run `python etl/etl_supply_chain.py`.
10. Run `database/integration_validation.sql` and confirm all reported issues are zero.
11. Run `database/metabase_setup.sql`.
12. Run `python analytics/run_analytics.py` if fresh CSV query outputs are needed.

Each Python file asks for the local PostgreSQL password at runtime. No database password is stored in this repository.

## Data notes

- Grocery baskets are based on the public Groceries Dataset.
- Supplier names and food-group coverage are based on NYC Good Food Purchasing data.
- HR inputs and some operational records are modeled data used to demonstrate and test the database design.
- Brooklyn locations are planned stores and therefore have no historical grocery sales.
- Supplier-product relationships, delivery events, inventory balances, expiration batches, employee schedules, and payroll-related records are demonstration data rather than actual ABC Foodmart history.

## Team

APAN 5310 Group 5: Tong Li, Yuehan Wu, and Meixuan Li.
