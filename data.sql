-- =====================================================================
-- Synthetic data: people, materials, customer orders, schemas
-- Run on a fresh database right after schema.sql.
-- setseed() makes random() repeatable: every run gives the same data.
--
-- Result:
--   customers        1000
--   operators          20
--   inspectors          8
--   materials          12
--   customer_order    500   (25 draft, ~15 cancelled, the rest confirmed)
--   schemas           500   (475 orders with v1, 25 of them also with v2)
--   schema_materials  one row per material of each schema
-- =====================================================================

BEGIN;

SELECT setseed(0.42);

---------------------- PEOPLE ----------------------

-- 1000 customers: first name + last name, numbered to stay distinct
INSERT INTO customers (name)
SELECT f.first || ' ' || l.last || ' #' || g
FROM generate_series(1, 1000) AS g
CROSS JOIN LATERAL (
    SELECT (ARRAY['Andrii','Olena','Taras','Iryna','Dmytro','Kateryna','Oleh','Nataliia',
                  'Serhii','Yuliia','Maksym','Oksana','Bohdan','Sofiia','Ivan','Mariia'])
           [1 + floor(random() * 16 + g * 0)::int] AS first
) f
CROSS JOIN LATERAL (
    SELECT (ARRAY['Shevchenko','Kovalenko','Bondarenko','Tkachenko','Kravchenko','Melnyk',
                  'Boiko','Kovalchuk','Oliinyk','Lysenko','Moroz','Petrenko','Savchenko','Rudenko'])
           [1 + floor(random() * 14 + g * 0)::int] AS last
) l
ORDER BY g;

INSERT INTO operators (name)
SELECT 'Operator ' || lpad(g::text, 2, '0') FROM generate_series(1, 20) AS g ORDER BY g;

INSERT INTO inspectors (name)
SELECT 'Inspector ' || lpad(g::text, 2, '0') FROM generate_series(1, 8) AS g ORDER BY g;

---------------------- MATERIALS ----------------------
-- Units: pcs = pieces, mm = length in millimetres, g = weight in grams.
-- available_qty is the free stock; it is large so that production can run later.

INSERT INTO materials (name, unit, available_qty) VALUES
    ('Oak board',        'pcs',  100000),
    ('Pine board',       'pcs',   60000),
    ('Ash board',        'pcs',   40000),
    ('Leather hide',     'pcs',    8000),
    ('Upholstery fabric','mm', 30000000),
    ('Foam block',       'pcs',   15000),
    ('Wood screw',       'pcs', 1500000),
    ('Wood glue',        'g',   2000000),
    ('Varnish',          'g',   5000000),
    ('Metal leg',        'pcs',   20000),
    ('Glass panel',      'pcs',    3000),
    ('Furniture hinge',  'pcs',   50000);

---------------------- PRODUCT TEMPLATES (helper, not stored) ----------------------
-- Base recipe of each product: material + quantity per one item.
-- Schemas are built from these, with small custom changes per order.

CREATE TEMP TABLE product_template (
    product_name text,
    material     text,
    qty          int
) ON COMMIT DROP;

INSERT INTO product_template VALUES
    ('Oak chair',          'Oak board',          4), ('Oak chair',          'Wood screw',       16),
    ('Oak chair',          'Wood glue',         50), ('Oak chair',          'Varnish',         120),

    ('Pine chair',         'Pine board',         4), ('Pine chair',         'Wood screw',       16),
    ('Pine chair',         'Wood glue',         50), ('Pine chair',         'Varnish',         120),

    ('Oak table',          'Oak board',          8), ('Oak table',          'Wood screw',       24),
    ('Oak table',          'Wood glue',        100), ('Oak table',          'Varnish',         300),

    ('Pine table',         'Pine board',         4), ('Pine table',         'Wood screw',       16),
    ('Pine table',         'Varnish',          250),

    ('Ash dining table',   'Ash board',         10), ('Ash dining table',   'Wood screw',       32),
    ('Ash dining table',   'Wood glue',        150), ('Ash dining table',   'Varnish',         400),

    ('Leather sofa',       'Leather hide',       3), ('Leather sofa',       'Oak board',         8),
    ('Leather sofa',       'Foam block',         4), ('Leather sofa',       'Wood screw',       40),
    ('Leather sofa',       'Wood glue',        200),

    ('Fabric sofa',        'Upholstery fabric',6000), ('Fabric sofa',       'Pine board',        8),
    ('Fabric sofa',        'Foam block',         4), ('Fabric sofa',        'Wood screw',       40),

    ('Oak wardrobe',       'Oak board',         14), ('Oak wardrobe',       'Furniture hinge',   4),
    ('Oak wardrobe',       'Wood screw',        48), ('Oak wardrobe',       'Varnish',         600),

    ('Pine bed',           'Pine board',        12), ('Pine bed',           'Wood screw',       32),
    ('Pine bed',           'Varnish',          400),

    ('Ash bookshelf',      'Ash board',          6), ('Ash bookshelf',      'Wood screw',       24),
    ('Ash bookshelf',      'Varnish',          200),

    ('Glass coffee table', 'Oak board',          4), ('Glass coffee table', 'Glass panel',       1),
    ('Glass coffee table', 'Wood screw',        12), ('Glass coffee table', 'Varnish',         150),

    ('Leather armchair',   'Leather hide',       1), ('Leather armchair',   'Foam block',        2),
    ('Leather armchair',   'Metal leg',          4), ('Leather armchair',   'Wood screw',       12);

---------------------- CUSTOMER ORDERS ----------------------
-- Inserted as draft first; statuses are set below by order id,
-- so the result does not depend on the order of inserted rows.

INSERT INTO customer_order (customer_id, product_name, ordered_qty)
SELECT
    1 + floor(random() * 1000)::int,
    p.product_name,
    CASE WHEN random() < 0.85 THEN 1 + floor(random() * 30)::int      -- usual orders: 1..30
                              ELSE 50 + floor(random() * 151)::int    -- big orders: 50..200
    END
FROM generate_series(1, 500) AS g
CROSS JOIN LATERAL (
    SELECT (ARRAY['Oak chair','Pine chair','Oak table','Pine table','Ash dining table',
                  'Leather sofa','Fabric sofa','Oak wardrobe','Pine bed','Ash bookshelf',
                  'Glass coffee table','Leather armchair'])
           [1 + floor(random() * 12 + g * 0)::int] AS product_name
) p
ORDER BY g;

-- every 20th order is still a draft (no accepted_at, no schema yet)  -> 25 orders
-- every 33rd non-draft order was cancelled after acceptance         -> ~15 orders
-- the rest are confirmed (accepted, schema locked, ready for production)
UPDATE customer_order
SET status      = CASE WHEN customer_order_id % 33 = 0 THEN 'cancelled' ELSE 'confirmed' END,
    accepted_at = timestamptz '2026-01-05 09:00+02'
                  + (customer_order_id * interval '15 hours')            -- spread over ~10 months
                  + (floor(random() * 480) * interval '1 minute')
WHERE customer_order_id % 20 <> 0;

---------------------- SCHEMAS ----------------------
-- Version 1 for every non-draft order (475 schemas).
-- Orders with id % 20 = 10 were revised: v1 stays unlocked, v2 is the locked one (25 schemas).
-- Total: 500 schemas.

INSERT INTO schemas (customer_order_id, name, version_no, created_at, is_locked)
SELECT
    co.customer_order_id,
    co.product_name || ' - order ' || co.customer_order_id,
    1,
    co.accepted_at + (1 + floor(random() * 24)) * interval '1 hour',
    (co.status = 'confirmed' AND co.customer_order_id % 20 <> 10)
FROM customer_order co
WHERE co.status <> 'draft'
ORDER BY co.customer_order_id;

INSERT INTO schemas (customer_order_id, name, version_no, created_at, is_locked)
SELECT
    s.customer_order_id,
    s.name,
    2,
    s.created_at + (2 + floor(random() * 3)) * interval '1 day',
    (co.status = 'confirmed')
FROM schemas s
JOIN customer_order co ON co.customer_order_id = s.customer_order_id
WHERE s.version_no = 1
  AND co.customer_order_id % 20 = 10
ORDER BY s.customer_order_id;

---------------------- SCHEMA MATERIALS ----------------------
-- Copy the product recipe into each schema.
-- Custom touch: boards (pcs of Oak/Pine/Ash) get +0..2 depending on the schema (size variant);
-- version 2 always uses one board more than version 1 (the reason for the revision).

INSERT INTO schema_materials (schema_id, material_id, qty_perunit)
SELECT
    s.schema_id,
    m.material_id,
    pt.qty
      + CASE WHEN m.name LIKE '% board'
             THEN (s.customer_order_id % 3) + (s.version_no - 1)
             ELSE 0
        END
FROM schemas s
JOIN customer_order   co ON co.customer_order_id = s.customer_order_id
JOIN product_template pt ON pt.product_name = co.product_name
JOIN materials        m  ON m.name = pt.material
ORDER BY s.schema_id, m.material_id;

COMMIT;

---------------------- QUICK CHECK ----------------------
SELECT 'customers' AS table_name, count(*) FROM customers
UNION ALL SELECT 'operators',        count(*) FROM operators
UNION ALL SELECT 'inspectors',       count(*) FROM inspectors
UNION ALL SELECT 'materials',        count(*) FROM materials
UNION ALL SELECT 'customer_order',   count(*) FROM customer_order
UNION ALL SELECT 'schemas',          count(*) FROM schemas
UNION ALL SELECT 'schema_materials', count(*) FROM schema_materials;
