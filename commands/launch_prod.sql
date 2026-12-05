BEGIN;

WITH update_prod AS
(
    UPDATE production_order
    SET status = 'in_progress'
    WHERE production_order_id = 101 and status = 'confirmed'
    RETURNING production_order_id, schema_id
),

customer_id AS
(
    SELECT customer_order_id
    FROM schemas
    WHERE schema_id = (SELECT schema_id FROM update_prod)
),

consumed as
(
INSERT INTO consumption_record (production_order_id, material_id, operator_id, qty)
SELECT p.production_order_id,
       p.material_id,
       1,
       p.reserved_qty
FROM production_order_component as p
JOIN update_prod AS u
ON u.production_order_id = p.production_order_id
)

UPDATE customer_order as co
SET status = 'in_progress'
FROM customer_id as ci
WHERE co.customer_order_id = ci.customer_order_id
      AND co.status = 'confirmed';

COMMIT;