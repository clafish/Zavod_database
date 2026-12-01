BEGIN;

UPDATE customer_order as co
SET status = 'confirmed',
    accepted_at = current_timestamp
WHERE customer_order_id = 101 AND
	  status = 'draft' and
	  EXISTS (
      SELECT 1 FROM schemas s
      WHERE s.customer_order_id = co.customer_order_id
        AND s.is_locked)
RETURNING customer_order_id, status;

COMMIT;