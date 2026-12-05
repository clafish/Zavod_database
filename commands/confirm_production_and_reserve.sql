BEGIN;

SELECT m.material_id
FROM materials m
JOIN schema_materials sm ON sm.material_id = m.material_id
JOIN production_order po ON po.schema_id = sm.schema_id
WHERE po.production_order_id = 101
ORDER BY m.material_id
FOR UPDATE OF m;

WITH schem AS (
    SELECT schema_id
    FROM production_order
    WHERE production_order_id = 101
),

customer_id AS (
    SELECT customer_order_id,
            is_locked
    FROM schemas
    WHERE schema_id = (SELECT * FROM schem)
),

customer_status AS (
    SELECT ci.customer_order_id,
            ci.is_locked,
            co.status
    FROM customer_id as ci
    LEFT JOIN customer_order as co
    ON ci.customer_order_id = co.customer_order_id
),

materials_needed AS
(
    SELECT s.schema_id,
           sm.material_id,
           sm.qty_perunit
    FROM schem as s
    LEFT JOIN schema_materials as sm
    ON s.schema_id = sm.schema_id
),

can_be_reserved AS
(
    SELECT mn.material_id,
           mn.qty_perunit * po.planned_qty as needed_for_proj,
           mn.qty_perunit * po.planned_qty <= m.available_qty as enough
    FROM materials_needed as mn
    JOIN production_order as po
    ON mn.schema_id = po.schema_id
    AND po.production_order_id = 101
    JOIN materials as m
    ON mn.material_id = m.material_id
),

all_enough AS
(
    SELECT bool_and(enough) as ok
    FROM can_be_reserved
),

confirmed as
(
    UPDATE production_order
    SET status = 'confirmed',
        confirmed_at = current_timestamp
    FROM customer_status as cs, all_enough as ae
    WHERE production_order_id = 101 and
          production_order.status = 'draft' and
          cs.status IN ('confirmed', 'in_progress') and
          cs.is_locked = true and
          ae.ok = true
RETURNING production_order_id, production_order.status
),

reserved as (
    INSERT INTO production_order_component (production_order_id, material_id, reserved_qty)
    SELECT c.production_order_id, cb.material_id, cb.needed_for_proj
    FROM confirmed as c
    CROSS JOIN can_be_reserved as cb
    WHERE c.status = 'confirmed'
    RETURNING material_id, reserved_qty
)

UPDATE materials as m
SET available_qty = m.available_qty - r.reserved_qty
FROM reserved as r
WHERE m.material_id = r.material_id
RETURNING m.material_id, m.available_qty;

COMMIT;