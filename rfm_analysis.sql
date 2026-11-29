/* ============================================================
   RFM Customer Segmentation (v2.1)
   Data: (link Kaggle)
   Output: view vw_rfm_customer – 1 row per customer
   ============================================================ */
use Final_Project
go
--1a. Check the definition of F
--Each row in fact_table is a line item, not a purchase
--Result: number of purchases < number of rows
-- --> a purchase may contain multiple rows -> F = COUNT(DISTINCT time_key)
SELECT COUNT(*) AS num_row,
       COUNT(DISTINCT CONCAT(coustomer_key, '-', time_key)) AS num_customer_time_pairs
FROM fact_table;
Go
-- 1b. Compare the max date in time_dim with the latest transaction date.
-- Use the latest transaction date as the reference date (not GETDATE),
-- so the result only changes when the data changes. Both dates = 2021-01-23.
SELECT MAX([date]) FROM time_dim;
SELECT MAX(T.[date]) FROM fact_table F JOIN time_dim T ON F.time_key = T.time_key;
go

-- =====================================================
-- 2. RFM VIEW
-- =====================================================
create or alter view vw_rfm_customer as
    with RFM as(
    -- R = number of days since the last purchase to the reference date
    -- F = number of purchases
    -- M = total spending, recomputed as quantity * unit_price.
    -- total_price is wrong in 8.08% of rows (10x or 100x too small), so it is not used.
    SELECT coustomer_key,
        DATEDIFF(DAY,max([date]),(SELECT MAX(TD.[date]) FROM fact_table FT JOIN time_dim TD ON FT.time_key = TD.time_key)) as R,
        COUNT(DISTINCT F.time_key) AS F,
        sum(quantity*unit_price) as M
    from [dbo].[fact_table] as F join [dbo].[time_dim] as T_D on F.time_key=T_D.time_key
    group by coustomer_key
    ),
    RFM_Score as(
    -- R is sorted in descending order because a small R = recent purchase = high score.
    -- coustomer_key is used as a tie-breaker: customers with the same R (ties)
    -- would otherwise be split into groups randomly, so the result would not be reproducible.
        select *,
            NTILE(5) over(order by R desc, [coustomer_key]) as R_score,
            NTILE(5) over(order by F ,[coustomer_key]) as F_score,
            NTILE(5) over(order by M, [coustomer_key]) as M_score
        from RFM
    ),
    FM as (
    -- FM_score is the average of F_score (number of purchases) and M_score (total spending).
    -- We use the average because it is on the same 1-5 scale as R_score,
    -- which makes it easy for readers to compare and understand.
    select *,((F_score+M_score)*1.0)/2 as FM_score
    from RFM_Score
    ),
    Type_Cus as(
    -- Segment customers on two dimensions: R and FM.
    -- A score (R_score or FM_score) >= 3 is considered "high".
    select *,
        case
            when R_score>=3 and FM_score>=3 then 'Champions'
            when R_score<3 and FM_score>=3 then 'At Risk'
            when R_score>=3 and FM_score<3 then 'New'
            when R_score<3 and FM_score<3 then 'Lost'
        end as Type_Customers
    from FM
    )
    SELECT coustomer_key,Type_Customers,R,F,M, R_score,FM_score
    from Type_Cus

go

-- =====================================================
-- 3. OUTPUT CHECKS
-- =====================================================
SELECT TOP 10 * FROM vw_rfm_customer;
SELECT Type_Customers, COUNT(*) as num_cus FROM vw_rfm_customer GROUP BY Type_Customers;
go

select Type_Customers, 
    count(*) as num_customers, count(*)*1.0/sum(count(*)) over() as pct_customers, 
    sum(M) as revenue, sum(M)*1.0/sum(sum(M)) over() as pct_revenue
from vw_rfm_customer
group by [Type_Customers]
order by revenue desc 
go

-- =====================================================
-- 4. DATA QUALITY CHECKS – total_price (2026-11-28/29)
-- Why M is calculated as quantity * unit_price (see README, Limitations 5)
-- =====================================================

-- 4a. How many rows have total_price <> quantity * unit_price?
-- ABS(...) > 0.01 instead of <> because float values are stored approximately.
-- Result: 80,817 of 1,000,000 rows (8.08%)
SELECT COUNT(*) AS total_rows,
       SUM(CASE WHEN ABS(quantity * unit_price - total_price) > 0.01 THEN 1 ELSE 0 END) AS mismatched_rows,
       100.0 * SUM(CASE WHEN ABS(quantity * unit_price - total_price) > 0.01 THEN 1 ELSE 0 END) / COUNT(*) AS pct_mismatched
FROM fact_table;
GO

-- 4b. Examples: total_price is 10x (sometimes 100x) smaller than quantity * unit_price
SELECT TOP 20 quantity, unit_price, total_price,
       quantity * unit_price                AS recalculated,
       quantity * unit_price - total_price  AS difference
FROM fact_table
WHERE ABS(quantity * unit_price - total_price) > 0.01;
GO

-- 4c. Which column is wrong? Compare unit_price with the item_dim table.
-- Result: 0 mismatches; rows after JOIN = 1,000,000 (no rows lost) -> unit_price is correct, total_price is wrong
SELECT COUNT(*) AS rows_after_join,
       SUM(CASE WHEN ABS(f.unit_price - i.unit_price) > 0.01 THEN 1 ELSE 0 END) AS price_mismatches
FROM fact_table AS f
JOIN item_dim AS i ON f.item_key = i.item_key;
GO

-- 4d. Pattern by quantity
-- Result: odd quantities 0%; even quantities ~17.6-18.0% mismatched; sum of mismatched rows = 80,817
SELECT quantity,
       COUNT(*) AS total_rows,
       SUM(CASE WHEN ABS(quantity * unit_price - total_price) > 0.01 THEN 1 ELSE 0 END) AS mismatched_rows,
       100.0 * SUM(CASE WHEN ABS(quantity * unit_price - total_price) > 0.01 THEN 1 ELSE 0 END) / COUNT(*) AS pct_mismatched
FROM fact_table
GROUP BY quantity
ORDER BY quantity;
GO

-- 4e. Is the error concentrated in some stores? (even quantities only)
-- Result: 726 stores, 13.27% - 22.91% -> spread evenly, no store stands out -> likely a data loading error
SELECT store_key,
       COUNT(*) AS total_rows,
       SUM(CASE WHEN ABS(quantity * unit_price - total_price) > 0.01 THEN 1 ELSE 0 END) AS mismatched_rows,
       100.0 * SUM(CASE WHEN ABS(quantity * unit_price - total_price) > 0.01 THEN 1 ELSE 0 END) / COUNT(*) AS pct_mismatched
FROM fact_table
WHERE quantity % 2 = 0
GROUP BY store_key
ORDER BY pct_mismatched DESC;
GO

-- 4f. Revenue missing because of the error
-- Result: 284,191,821 = about 37.3% of corrected revenue (761,449,778)
-- After the fix, 1,103 customers (12.0%) moved to a different segment; R and F did not change.
SELECT SUM(quantity * unit_price - total_price) AS missing_revenue,
       SUM(quantity * unit_price)               AS corrected_revenue
FROM fact_table;
GO