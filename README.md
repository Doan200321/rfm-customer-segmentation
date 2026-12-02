# RFM Customer Segmentation (SQL Server)

Segmenting 9,191 e-commerce customers into four groups with RFM (Recency, Frequency, Monetary) to decide which customers a marketing team should focus on.

**Main finding:** At Risk customers (22.5% of customers) spend about as much per person as Champions, and together they account for 26% of revenue. They are high-value customers who haven't purchased recently, so they are the best target for a retention campaign.

**Data quality:** while upgrading this project, I found that `total_price` is wrong in 8.08% of rows. After fixing it, 1,103 customers (12.0%) moved to a different segment (see [Limitations 5](#limitations)).

## Files
| File | Content |
|---|---|
| `rfm_analysis.sql` | Data checks, the RFM view `vw_rfm_customer`, output checks and data quality checks |
| RFM_At_Risk_summary_VI.pdf | 4-slide summary for a marketing manager (Vietnamese): conclusion first, corrected budget |
| RFM_At_Risk_summary_VI.pptx | Editable version of the slides 

## Approach

### 1. Data
- **Source:** Kaggle – [E-commerce Data Analysis](https://www.kaggle.com/datasets/mmohaiminulislam/ecommerce-data-analysis). The data follows a **star schema** (one fact table and several dimension tables).
- **Grain of `fact_table`:** each **row** is one product in one purchase (a line item). A purchase with multiple products creates multiple rows.
- **9,191 customers.** Every customer has purchased at least once.

### 2. Defining R, F and M
- **R (Recency)** is the number of days between a customer's most recent purchase and the **reference date**.
- **Reference date = 2021-01-23** (the last transaction date in the dataset). We do not use `GETDATE()`, because it would add about five years to every customer's R, making the values meaningless, and the results would change every time the query runs, so they could not be reproduced.
- **F (Frequency)** is the number of purchases, calculated as `COUNT(DISTINCT time_key)`. One purchase can have many rows (one per product), but all of them share the same `time_key`, so counting distinct `time_key` values counts actual purchases.
- **M (Monetary)** is the total amount a customer has spent, calculated as `SUM(quantity × unit_price)`. We do not use `total_price` because it is wrong in 8.08% of rows (see Limitations 5).

### 3. Scoring
- We used `NTILE(5)` to split customers into five equal groups (20% each), giving each customer a score from 1 to 5. For R, customers are sorted in descending order, so a smaller R (a more recent purchase) gets a higher score.
- **Tie-breaker:** many customers have the same value (for example, the same R). Without an additional rule, customers at the boundary between two groups are assigned randomly, so each run can produce different results. We added `coustomer_key` as a tie-breaker, so every run produces the same result.

### 4. Customer segmentation
We used a **two-axis framework**: R (whether a customer has purchased recently) × FM (customer value). This creates four segments:

| | Low FM (< 3) | High FM (≥ 3) |
|---|---|---|
| **High R (≥ 3)** | New / Potential | Champions |
| **Low R (< 3)** | Lost | At Risk |

- **FM_score** is the average of F_score and M_score. We used the average instead of the sum because it keeps FM on the same scale as R_score (1–5), so it is easier to compare.
- A score is considered "high" when it is at least 3. Note: with `NTILE(5)`, R ≥ 3 includes 60% of customers, so the definition of "recent purchase" is relatively broad. A threshold of ≥ 4 would be stricter (40% of customers).
- In the old design, all four segments required R_score ≥ 4, so 74% of customers fell into "Other". In the new design, every customer belongs to exactly one segment, and each segment has one marketing action.

### 5. Validation
- The maximum date in `time_dim` and in `fact_table` (joined with `time_dim`) is the same: 2021-01-23.
- The four segments add up to 9,191, which equals the number of distinct customers in `fact_table`. This means no customer is missing or counted twice.
- The customer percentages and the revenue percentages each add up to 100%.
- There is no "Other" or "nan" segment left.
- After recalculating M (v2.1): total M increased by 284,191,821, which equals the total difference `quantity × unit_price − total_price` in `fact_table`, and no customer's R or F changed.

## Findings

| Segment | Customers | % of customers | % of revenue | Avg. revenue per customer |
|---|---|---|---|---|
| Champions | 3,246 | 35.3% | 40.7% | ≈95.5k |
| At Risk | 2,069 | 22.5% | 26.1% | ≈96.0k |
| New / Potential | 2,268 | 24.7% | 19.5% | ≈65.3k |
| Lost | 1,608 | 17.5% | 13.7% | ≈65.1k |
| **Total** | **9,191** | 100% | 100% | |

1. **Customer distribution by segment:** Champions account for 35.3% of customers and 40.7% of revenue, At Risk for 22.5% and 26.1%, New for 24.7% and 19.5%, and Lost for 17.5% and 13.7%.
2. **Main insight:** Each At Risk customer spends about as much as a Champion (≈96.0k vs ≈95.5k), and the At Risk segment accounts for 26% of revenue. These are high-value customers who haven't purchased recently.
3. **Recommendation:** Run a retention campaign for the At Risk segment, for example personalized discounts on products they bought before and a short survey asking why they haven't purchased recently. Estimated budget ceiling ≈ 0.94 million (2,069 customers × assumed 20% return × 2.7 purchases in 60 days × 826 per purchase); test on a small group first.

## Limitations
1. Every customer has purchased at least once, so we cannot analyze customers who have never purchased.
2. The threshold R_score ≥ 3 includes 60% of customers, so the definition of "recent purchase" is relatively broad.
3. Frequency is counted by distinct `time_key` because the dataset has no order ID.
4. The data ends on 2021-01-23, so the results describe customer behavior at that time. They may not reflect the current market, because prices and buying habits have changed. To use this analysis today, we would need to rerun it on new data.
5. **Data quality – `total_price`.** We cannot verify the data against its original source, so we checked it internally. In 8.08% of transactions (80,817 of 1,000,000 rows), `total_price` is exactly 10 times smaller than `quantity × unit_price` (in some rows, 100 times). `unit_price` matches the `item_dim` table in 100% of rows, so the wrong column is `total_price`. The error only appears in orders with an even quantity and is spread evenly across 726 stores, which suggests an error during data loading. We therefore recalculated M as `quantity × unit_price`. As a result, 1,103 customers (about 12.0%) moved to a different segment.
6. The dataset has limited information about customers: there is no data on sales channels, real demographics or website behavior. Therefore, the segments are based only on transactions, and we cannot explain why At Risk customers stopped buying.

## Changelog
- **v2.1 (2026-11-29):** M recalculated as `quantity × unit_price` (see Limitations 5); data quality checks added to `rfm_analysis.sql`.
- **v2 (2026-11):** fixed the R reference date (no `GETDATE()`), new four-segment design, tie-breaker for reproducible scores.
- **v1:** first version of the project.
- v2.2 (2026-12-02): added a 4-slide summary; corrected the budget estimate (from lifetime spend to per-purchase spend over 60 days).
