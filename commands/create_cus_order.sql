BEGIN;

INSERT INTO customer_order (customer_id, product_name, ordered_qty)
VALUES (1, 'Oak chair', 10)
RETURNING customer_order_id, status;

COMMIT;