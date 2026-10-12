-- Normalize active household budget order without touching archived or personal rows.
-- Re-running this statement preserves the same deterministic contiguous sequence.
WITH ranked_household_budgets AS (
    SELECT
        id,
        ROW_NUMBER() OVER (
            PARTITION BY household_id
            ORDER BY display_order, created_at, id
        ) - 1 AS normalized_display_order
    FROM finanzapp_budgets
    WHERE household_id IS NOT NULL
      AND is_archived = FALSE
)
UPDATE finanzapp_budgets AS budget
SET display_order = ranked_household_budgets.normalized_display_order
FROM ranked_household_budgets
WHERE budget.id = ranked_household_budgets.id
  AND budget.display_order IS DISTINCT FROM ranked_household_budgets.normalized_display_order;
