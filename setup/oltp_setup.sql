-- =====================================================================
-- DSC 592 · Data Engineering · Lecture 24: a store's OLTP database
--
-- Creates the schema  dsc592.oltp  with five normalized tables, the way a
-- store's checkout system would keep them (current state only):
--   categories    6 product categories
--   products      60 products (current list price)
--   customers     500 customers, in the same 15 store cities as L11
--   orders        20,000 orders, Jan 1 - Nov 22, 2026; about 5% cancelled
--   order_lines   1-3 lines per order, with the price actually paid
--
-- In Lecture 24 you build a star schema (dsc592.star) from these tables.
--
-- How to run (SQL editor or a SQL notebook): run all statements.
-- Deterministic: everyone gets exactly the same rows. Safe to rerun.
-- =====================================================================

USE CATALOG dsc592;
CREATE SCHEMA IF NOT EXISTS oltp
COMMENT 'Lecture 24: a store checkout database (normalized, current state only)';
USE SCHEMA oltp;

-- ---------------------------------------------------------------------
-- categories: a small lookup table
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE categories AS
SELECT * FROM VALUES
  (1, 'Electronics'), (2, 'Home'), (3, 'Grocery'),
  (4, 'Clothing'),    (5, 'Sports'), (6, 'Toys')
AS t(category_id, category_name);

-- ---------------------------------------------------------------------
-- products: 60 products, 10 per category; price = today's list price
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE products AS
WITH p AS (
  SELECT id                             AS product_id,
         CAST((id - 1) % 6 + 1 AS INT)  AS category_id,
         CAST((id - 1) DIV 6 + 1 AS INT) AS k
  FROM (SELECT explode(sequence(1, 60)) AS id)
)
SELECT product_id,
       element_at(element_at(array(
         array('Headphones', 'Phone Charger', 'Laptop Stand', 'Webcam', 'Bluetooth Speaker',
               'USB Hub', 'Keyboard', 'Mouse', 'Monitor', 'Smartwatch'),
         array('Coffee Maker', 'Desk Lamp', 'Throw Pillow', 'Bath Towel', 'Cookware Set',
               'Blender', 'Wall Clock', 'Storage Bin', 'Area Rug', 'Candle'),
         array('Coffee Beans', 'Olive Oil', 'Pasta', 'Granola', 'Green Tea',
               'Dark Chocolate', 'Honey', 'Rice', 'Almonds', 'Sparkling Water'),
         array('T-Shirt', 'Jeans', 'Hoodie', 'Rain Jacket', 'Sneakers',
               'Socks', 'Baseball Cap', 'Sweater', 'Shorts', 'Scarf'),
         array('Yoga Mat', 'Dumbbells', 'Tennis Balls', 'Water Bottle', 'Bike Helmet',
               'Running Shorts', 'Jump Rope', 'Basketball', 'Soccer Ball', 'Fitness Tracker'),
         array('Puzzle', 'Building Blocks', 'Board Game', 'Plush Bear', 'Toy Car',
               'Art Kit', 'Kite', 'Card Game', 'Science Kit', 'Doll')),
         category_id), k)                                        AS product_name,
       category_id,
       CAST(5 + pmod(hash(product_id, 'price'), 19500) / 100.0 AS DECIMAL(10, 2)) AS price
FROM p;

-- ---------------------------------------------------------------------
-- customers: 500 customers in the 15 store cities (the list cleaned in L11)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE customers AS
WITH k AS (
  SELECT customer_id,
         pmod(hash(customer_id, 'first'), 20) + 1 AS fi,
         pmod(hash(customer_id, 'last'),  20) + 1 AS li,
         pmod(hash(customer_id, 'city'),  15) + 1 AS ci,
         pmod(hash(customer_id, 'seg'),    3) + 1 AS si
  FROM (SELECT explode(sequence(1, 500)) AS customer_id)
)
SELECT customer_id,
       concat(element_at(array('Ava', 'Ben', 'Chloe', 'Daniel', 'Emma', 'Felix', 'Grace', 'Henry', 'Isla', 'Jack',
                               'Kira', 'Liam', 'Maya', 'Noah', 'Olivia', 'Owen', 'Priya', 'Ryan', 'Sofia', 'Zoe'), fi),
              ' ',
              element_at(array('Adams', 'Brown', 'Chen', 'Davis', 'Garcia', 'Hall', 'Johnson', 'Kim', 'Lee', 'Lopez',
                               'Martin', 'Nguyen', 'Patel', 'Reed', 'Smith', 'Taylor', 'Turner', 'Walker', 'White', 'Young'), li))
                                                                         AS name,
       element_at(array('Wilmington', 'Raleigh', 'Charlotte', 'Durham', 'Atlanta', 'Savannah', 'Charleston', 'Columbia',
                        'Richmond', 'Norfolk', 'Nashville', 'Orlando', 'Miami', 'Austin', 'Houston'), ci) AS city,
       element_at(array('NC', 'NC', 'NC', 'NC', 'GA', 'GA', 'SC', 'SC',
                        'VA', 'VA', 'TN', 'FL', 'FL', 'TX', 'TX'), ci)        AS state,
       element_at(array('Consumer', 'Corporate', 'SMB'), si)               AS segment,
       timestampadd(HOUR, pmod(hash(customer_id, 'created'), 8760), TIMESTAMP'2025-01-01 00:00:00') AS created_at
FROM k;

-- ---------------------------------------------------------------------
-- orders: one row per order (the "header"); status completed or cancelled
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE orders AS
SELECT order_id,
       1 + pmod(hash(order_id, 'cust'), 500) AS customer_id,
       timestampadd(MINUTE, 480 + pmod(hash(order_id, 'min'), 720),          -- between 08:00 and 20:00
                    CAST(date_add(DATE'2026-01-01', pmod(hash(order_id, 'day'), 326)) AS TIMESTAMP)) AS order_ts,
       CASE WHEN pmod(hash(order_id, 'status'), 20) = 0 THEN 'cancelled' ELSE 'completed' END AS status
FROM (SELECT explode(sequence(1, 20000)) AS order_id);

-- ---------------------------------------------------------------------
-- order_lines: 1-3 lines per order; unit_price = the price paid that day
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE order_lines AS
WITH lines AS (
  SELECT order_id,
         explode(sequence(1, 1 + pmod(hash(order_id, 'lines'), 3))) AS line_no
  FROM orders
),
picked AS (
  SELECT order_id, line_no,
         1 + pmod(hash(order_id, line_no, 'prod'), 60)          AS product_id,
         1 + pmod(hash(order_id, line_no, 'qty'), 4)            AS quantity,
         5 * pmod(hash(order_id, line_no, 'disc'), 4)           AS discount_pct,   -- 0, 5, 10 or 15
         pmod(hash(order_id, line_no, 'pchg'), 5)               AS price_change    -- 0-4: some prices changed later
  FROM lines
)
SELECT x.order_id, x.line_no, x.product_id, x.quantity,
       CAST(p.price * (1 - 0.05 * x.price_change) AS DECIMAL(10, 2)) AS unit_price,   -- price at the time of the order
       x.discount_pct
FROM picked AS x
JOIN products AS p ON x.product_id = p.product_id;

-- ---------------------------------------------------------------------
-- Check: expected 6 / 60 / 500 / 20,000 / about 40,000 rows
-- ---------------------------------------------------------------------
SELECT 'categories' AS table_name, COUNT(*) AS n_rows FROM categories
UNION ALL SELECT 'products',    COUNT(*) FROM products
UNION ALL SELECT 'customers',   COUNT(*) FROM customers
UNION ALL SELECT 'orders',      COUNT(*) FROM orders
UNION ALL SELECT 'order_lines', COUNT(*) FROM order_lines;
