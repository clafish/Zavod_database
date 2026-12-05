BEGIN;

with new_schema AS
(
INSERT INTO schemas (customer_order_id, name)
VALUES (42, 'Oak table - order 42')
RETURNING schema_id
)

INSERT INTO schema_materials (schema_id, material_id, qty_perunit)
SELECT schema_id, m.material_id, m.qty
FROM new_schema
CROSS JOIN (VALUES (1, 8),     -- Oak board
                   (7, 24),    -- Wood screw
                   (9, 300))   -- Varnish
           AS m(material_id, qty);

UPDATE schemas
SET is_locked = True
WHERE customer_order_id = 42;

COMMIT;