-- =====================================================================
-- Synthetic production history
-- Run after schema.sql and data.sql on a fresh database.
--
-- What it does:
--   1. Adds ~7000 older customer orders (2023 - Nov 2026). Each gets its own
--      schema, copied from an existing locked schema of data.sql
--      (same product, same materials and quantities). No new recipes are invented.
--   2. Runs production for the confirmed customer orders by the model rules:
--      reserve -> start (full write-off) -> output -> inspection/scrap ->
--      completion -> follow-up order (101_1, 101_2) for scrap or a partial start.
--   3. Sets customer_order.status from the result:
--      done when accepted = ordered_qty, in_progress when a production order
--      has started, cancelled when its only production order was cancelled.
--   4. Subtracts active reserves (confirmed / in_progress orders) from available_qty.
--
-- Older orders are finished (done) or cancelled. Orders accepted from
-- 2026-10-15 are still active (draft / confirmed / in_progress), and nothing
-- is dated after 2026-11-30.
-- Stock for finished orders is assumed to have been replenished by deliveries,
-- which the model does not track (see "Simplifications" in the rules).
--
-- Left untouched for the team's demo scenarios:
--   - the 25 draft customer orders of data.sql;
--   - confirmed customer orders of data.sql with customer_order_id % 8 = 1
--     (no production orders yet).
--
-- This is a one-off generator script (anonymous DO block), not part of the model.
-- setseed() makes every run produce the same data.
-- =====================================================================

DO $$
DECLARE
    v_now        constant timestamptz := timestamptz '2026-11-30 09:00+02';
    v_active_from constant timestamptz := timestamptz '2026-10-15 00:00+02';
    v_reasons    constant text[] := ARRAY['Crack in wood', 'Surface defect', 'Wrong dimensions',
                                          'Weak joint', 'Finish defect', 'Upholstery tear'];
    v_src        int[];      -- locked schemas of data.sql (sources for copying)
    v_ops        int;        -- number of operators
    v_insp       int;        -- number of inspectors
    v_root_no    int := 100; -- counter for root order numbers (101, 102, ...)

    co           record;
    v_src_id     int;
    v_co_id      int;
    v_sch_id     int;
    v_acc        timestamptz;
    v_qty        int;

    v_active     boolean;
    v_outcome    text;       -- done / cancelled / cancel_redo / partial / draft / confirmed / in_progress
    v_remaining  int;
    v_n          int;        -- 0 = root, 1 = _1, 2 = _2 ...
    v_root_id    int;
    v_po_id      int;
    v_order_num  text;
    v_planned    int;
    v_t          timestamptz;
    v_conf       timestamptz;
    v_start      timestamptz;
    v_tb         timestamptz;
    v_ti         timestamptz;
    v_last       timestamptz;
    v_batches    int;
    v_bqty       int;
    v_left       int;
    v_scrap      int;
    v_bscrap     int;
    v_insp_id    int;
    v_acc_sum    int;
    v_scr_sum    int;
    v_part       int;
    v_started    boolean;
BEGIN
    PERFORM setseed(0.4242);

    SELECT array_agg(schema_id ORDER BY schema_id) INTO v_src FROM schemas WHERE is_locked;
    SELECT count(*) INTO v_ops  FROM operators;
    SELECT count(*) INTO v_insp FROM inspectors;

    ------------------------------------------------------------------
    -- 1. Older customer orders, each with a copy of an existing schema
    ------------------------------------------------------------------
    FOR i IN 1..7000 LOOP
        v_src_id := v_src[1 + floor(random() * array_length(v_src, 1))::int];

        v_acc := timestamptz '2023-01-02 09:00+02'
                 + random() * (timestamptz '2026-11-25 09:00+02' - timestamptz '2023-01-02 09:00+02');

        v_qty := CASE WHEN random() < 0.85 THEN 1 + floor(random() * 30)::int
                      ELSE 50 + floor(random() * 151)::int END;

        INSERT INTO customer_order (customer_id, product_name, ordered_qty, accepted_at, status)
        SELECT 1 + floor(random() * 1000)::int, co2.product_name, v_qty, v_acc, 'confirmed'
        FROM schemas s
        JOIN customer_order co2 ON co2.customer_order_id = s.customer_order_id
        WHERE s.schema_id = v_src_id
        RETURNING customer_order_id INTO v_co_id;

        INSERT INTO schemas (customer_order_id, name, version_no, created_at, is_locked)
        SELECT v_co_id, co2.product_name || ' - order ' || v_co_id, 1,
               v_acc + (1 + floor(random() * 24)) * interval '1 hour', true
        FROM customer_order co2 WHERE co2.customer_order_id = v_co_id
        RETURNING schema_id INTO v_sch_id;

        INSERT INTO schema_materials (schema_id, material_id, qty_perunit)
        SELECT v_sch_id, material_id, qty_perunit
        FROM schema_materials WHERE schema_id = v_src_id;
    END LOOP;

    ------------------------------------------------------------------
    -- 2. Production for confirmed customer orders, oldest first
    ------------------------------------------------------------------
    FOR co IN
        SELECT c.customer_order_id, c.ordered_qty, c.accepted_at, s.schema_id, s.created_at
        FROM customer_order c
        CROSS JOIN LATERAL (                       -- latest locked version of the schema
            SELECT schema_id, created_at FROM schemas
            WHERE customer_order_id = c.customer_order_id AND is_locked
            ORDER BY version_no DESC LIMIT 1
        ) s
        WHERE c.status = 'confirmed'
          AND NOT (c.customer_order_id <= 500 AND c.customer_order_id % 8 = 1)   -- demo pool
        ORDER BY c.accepted_at, c.customer_order_id
    LOOP
        v_active := co.accepted_at >= v_active_from;

        IF v_active THEN
            v_outcome := CASE WHEN random() < 0.20 THEN 'draft'
                              WHEN random() < 0.45 THEN 'confirmed'
                              ELSE 'in_progress' END;
        ELSE
            v_outcome := CASE WHEN random() < 0.03 THEN 'cancelled'
                              WHEN random() < 0.02 THEN 'cancel_redo'
                              WHEN random() < 0.05 THEN 'partial'
                              ELSE 'done' END;
        END IF;

        v_root_no   := v_root_no + 1;
        v_t         := co.created_at + (1 + floor(random() * 48)) * interval '1 hour';

        -- cancelled before start: from draft (no reserve) or from confirmed (reserve returned)
        IF v_outcome IN ('cancelled', 'cancel_redo') THEN
            v_conf := v_t + (1 + floor(random() * 48)) * interval '1 hour';
            IF random() < 0.5 THEN
                INSERT INTO production_order (schema_id, root_order_id, order_num, planned_qty, status, confirmed_at)
                VALUES (co.schema_id, NULL, v_root_no::text, co.ordered_qty, 'cancelled', NULL);
            ELSE
                INSERT INTO production_order (schema_id, root_order_id, order_num, planned_qty, status, confirmed_at)
                VALUES (co.schema_id, NULL, v_root_no::text, co.ordered_qty, 'cancelled', v_conf)
                RETURNING production_order_id INTO v_po_id;
                -- the reservation stays as history; the qty went back to available_qty
                INSERT INTO production_order_component (production_order_id, material_id, reserved_qty)
                SELECT v_po_id, material_id, qty_perunit * co.ordered_qty
                FROM schema_materials WHERE schema_id = co.schema_id;
            END IF;

            IF v_outcome = 'cancelled' THEN
                UPDATE customer_order SET status = 'cancelled' WHERE customer_order_id = co.customer_order_id;
                CONTINUE;
            END IF;

            -- cancel_redo: a new root order replaces the cancelled one
            v_root_no := v_root_no + 1;
            v_t := v_conf + (1 + floor(random() * 3)) * interval '1 day';
        END IF;

        v_remaining := co.ordered_qty;
        v_n         := 0;
        v_root_id   := NULL;
        v_started   := false;

        LOOP
            v_planned := v_remaining;
            IF v_n = 0 AND v_outcome = 'partial' AND v_remaining > 1 THEN
                -- not enough material: start what the scarcest material allows
                v_planned := greatest(1, floor(v_remaining * (0.4 + random() * 0.4))::int);
            END IF;

            v_order_num := CASE WHEN v_n = 0 THEN v_root_no::text ELSE v_root_no || '_' || v_n END;
            v_conf      := v_t + (1 + floor(random() * 3)) * interval '1 day';

            -- draft: created, not confirmed yet
            IF v_active AND (v_outcome = 'draft' OR v_conf > v_now) THEN
                INSERT INTO production_order (schema_id, root_order_id, order_num, planned_qty, status, confirmed_at)
                VALUES (co.schema_id, v_root_id, v_order_num, v_planned, 'draft', NULL);
                EXIT;
            END IF;

            -- confirmed: material reserved
            INSERT INTO production_order (schema_id, root_order_id, order_num, planned_qty, status, confirmed_at)
            VALUES (co.schema_id, v_root_id, v_order_num, v_planned, 'confirmed', v_conf)
            RETURNING production_order_id INTO v_po_id;
            v_root_id := coalesce(v_root_id, v_po_id);

            INSERT INTO production_order_component (production_order_id, material_id, reserved_qty)
            SELECT v_po_id, material_id, qty_perunit * v_planned
            FROM schema_materials WHERE schema_id = co.schema_id;

            v_start := v_conf + (1 + floor(random() * 3)) * interval '1 day';
            IF v_active AND (v_outcome = 'confirmed' OR v_start > v_now) THEN
                EXIT;
            END IF;

            -- start: the whole reserve is written off, one record per material
            UPDATE production_order SET status = 'in_progress' WHERE production_order_id = v_po_id;
            v_started := true;

            INSERT INTO consumption_record (production_order_id, material_id, operator_id, qty, recorded_at)
            SELECT v_po_id, material_id, 1 + floor(random() * v_ops)::int, reserved_qty, v_start
            FROM production_order_component WHERE production_order_id = v_po_id;

            -- overconsumption in ~5% of orders: 1-2 extra boards taken from available_qty
            IF random() < 0.05 THEN
                INSERT INTO consumption_record (production_order_id, material_id, operator_id, qty, recorded_at)
                SELECT v_po_id, pc.material_id, 1 + floor(random() * v_ops)::int,
                       1 + floor(random() * 2)::int, v_start + interval '1 day'
                FROM production_order_component pc
                JOIN materials m ON m.material_id = pc.material_id
                WHERE pc.production_order_id = v_po_id AND m.name LIKE '% board'
                ORDER BY pc.material_id LIMIT 1;
            END IF;

            -- scrap for this order: ~30% of root orders, ~15% of first follow-ups, none after that
            v_scrap := 0;
            IF (v_n = 0 AND random() < 0.30) OR (v_n = 1 AND random() < 0.15) THEN
                v_scrap := 1 + floor(random() * greatest(1, v_planned / 10))::int;
            END IF;

            -- output in 1-4 batches; every batch is inspected
            v_batches := 1 + floor(random() * least(4, v_planned))::int;
            v_left    := v_planned;
            v_tb      := v_start;
            v_acc_sum := 0;
            v_scr_sum := 0;
            v_last    := v_start;

            FOR b IN 1..v_batches LOOP
                v_bqty := CASE WHEN b = v_batches THEN v_left
                               ELSE greatest(1, v_left / (v_batches - b + 1)) END;
                v_tb := v_tb + (1 + floor(random() * 2)) * interval '1 day'
                             + floor(random() * 8) * interval '1 hour';
                EXIT WHEN v_active AND v_tb > v_now;      -- still being produced

                INSERT INTO production_record (production_order_id, operator_id, qty, recorded_at)
                VALUES (v_po_id, 1 + floor(random() * v_ops)::int, v_bqty, v_tb);
                v_left := v_left - v_bqty;

                v_ti := v_tb + (2 + floor(random() * 5)) * interval '1 hour';
                EXIT WHEN v_active AND v_ti > v_now;      -- produced, not inspected yet

                v_bscrap := least(v_scrap - v_scr_sum, v_bqty);
                INSERT INTO inspection (production_order_id, inspector_id, accepted_qty, inspected_at)
                VALUES (v_po_id, 1 + floor(random() * v_insp)::int, v_bqty - v_bscrap, v_ti)
                RETURNING inspection_id INTO v_insp_id;

                IF v_bscrap > 0 THEN
                    IF v_bscrap >= 2 AND random() < 0.3 THEN           -- two different reasons
                        v_part := v_bscrap / 2;
                        INSERT INTO scrap_record (inspection_id, reason, qty) VALUES
                            (v_insp_id, v_reasons[1 + floor(random() * 6)::int], v_part),
                            (v_insp_id, v_reasons[1 + floor(random() * 6)::int], v_bscrap - v_part);
                    ELSE
                        INSERT INTO scrap_record (inspection_id, reason, qty)
                        VALUES (v_insp_id, v_reasons[1 + floor(random() * 6)::int], v_bscrap);
                    END IF;
                END IF;

                v_acc_sum := v_acc_sum + v_bqty - v_bscrap;
                v_scr_sum := v_scr_sum + v_bscrap;
                v_last    := v_ti;
            END LOOP;

            -- active orders stay in_progress
            IF v_active THEN
                EXIT;
            END IF;

            -- completion: snapshot of the result
            INSERT INTO production_completion (production_order_id, accepted_qty, scrapped_qty, closed_at, note)
            VALUES (v_po_id, v_acc_sum, v_scr_sum,
                    v_last + (1 + floor(random() * 12)) * interval '1 hour',
                    CASE WHEN v_scr_sum > 0 AND v_acc_sum + v_scr_sum = v_planned
                              AND v_remaining - v_acc_sum > 0
                         THEN 'Shortfall covered by follow-up order'
                         WHEN v_planned < v_remaining THEN 'Partial start: not enough material'
                         ELSE NULL END);
            UPDATE production_order SET status = 'done' WHERE production_order_id = v_po_id;

            v_remaining := v_remaining - v_acc_sum;
            EXIT WHEN v_remaining <= 0;

            -- follow-up order for the shortfall
            v_n := v_n + 1;
            v_t := v_last + (2 + floor(random() * 22)) * interval '1 hour';
        END LOOP;

        ------------------------------------------------------------------
        -- 3. Customer order status follows its production orders
        ------------------------------------------------------------------
        IF NOT v_active THEN
            UPDATE customer_order SET status = 'done' WHERE customer_order_id = co.customer_order_id;
        ELSIF v_started THEN
            UPDATE customer_order SET status = 'in_progress' WHERE customer_order_id = co.customer_order_id;
        END IF;
    END LOOP;

    ------------------------------------------------------------------
    -- 4. Active reserves and overconsumption reduce the free stock
    ------------------------------------------------------------------
    UPDATE materials m
    SET available_qty = m.available_qty - x.used
    FROM (
        SELECT material_id, sum(qty) AS used FROM (
            -- reserves of orders that are confirmed or running
            SELECT pc.material_id, pc.reserved_qty AS qty
            FROM production_order_component pc
            JOIN production_order po ON po.production_order_id = pc.production_order_id
            WHERE po.status IN ('confirmed', 'in_progress')
            UNION ALL
            -- extra write-offs above the reserve of running orders
            SELECT cr.material_id, cr.qty - pc.reserved_qty
            FROM (SELECT production_order_id, material_id, sum(qty) AS qty
                  FROM consumption_record GROUP BY 1, 2) cr
            JOIN production_order_component pc USING (production_order_id, material_id)
            JOIN production_order po ON po.production_order_id = cr.production_order_id
            WHERE po.status = 'in_progress' AND cr.qty > pc.reserved_qty
        ) t
        GROUP BY material_id
    ) x
    WHERE x.material_id = m.material_id;
END $$;

---------------------- QUICK CHECK ----------------------
SELECT 'production_order' AS table_name, count(*) FROM production_order
UNION ALL SELECT 'production_order_component', count(*) FROM production_order_component
UNION ALL SELECT 'consumption_record',         count(*) FROM consumption_record
UNION ALL SELECT 'production_record',          count(*) FROM production_record
UNION ALL SELECT 'inspection',                 count(*) FROM inspection
UNION ALL SELECT 'scrap_record',               count(*) FROM scrap_record
UNION ALL SELECT 'production_completion',      count(*) FROM production_completion
UNION ALL SELECT 'customer_order',             count(*) FROM customer_order
UNION ALL SELECT 'schemas',                    count(*) FROM schemas;

SELECT status, count(*) AS production_orders FROM production_order GROUP BY status ORDER BY status;
SELECT status, count(*) AS customer_orders   FROM customer_order   GROUP BY status ORDER BY status;
