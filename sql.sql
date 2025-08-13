
-- =========================
-- SCHEMA (DDL)
-- =========================
CREATE TABLE sellers (
  seller_id      INT PRIMARY KEY,
  seller_name    TEXT,
  join_date      DATE,
  location_state TEXT,
  location_city  TEXT,
  seller_tier    TEXT
);

CREATE TABLE customers (
  customer_id         INT PRIMARY KEY,
  signup_date         DATE,
  state               TEXT,
  city                TEXT,
  acquisition_channel TEXT
);

CREATE TABLE products (
  product_id   INT PRIMARY KEY,
  seller_id    INT REFERENCES sellers(seller_id),
  category     TEXT,
  sub_category TEXT,
  price        NUMERIC(12,2),
  listed_date  DATE
);

CREATE TABLE orders (
  order_id         INT PRIMARY KEY,
  customer_id      INT REFERENCES customers(customer_id),
  order_date       DATE,
  payment_method   TEXT,
  order_status     TEXT,
  ship_date        DATE,
  delivery_date    DATE,
  shipping_carrier TEXT,
  fulfillment_type TEXT
);

CREATE TABLE order_items (
  order_item_id INT PRIMARY KEY,
  order_id      INT REFERENCES orders(order_id),
  product_id    INT REFERENCES products(product_id),
  seller_id     INT REFERENCES sellers(seller_id),
  quantity      INT,
  unit_price    NUMERIC(12,2),
  discount_pct  NUMERIC(5,2),
  total_price   NUMERIC(12,2)
);

CREATE TABLE reviews (
  review_id   INT PRIMARY KEY,
  order_id    INT REFERENCES orders(order_id),
  rating      INT,
  review_date DATE
);

CREATE TABLE returns (
  return_id    INT PRIMARY KEY,
  order_item_id INT REFERENCES order_items(order_item_id),
  return_reason TEXT,
  return_date   DATE,
  refund_amount NUMERIC(12,2)
);

CREATE TABLE product_views (
  view_id     INT PRIMARY KEY,
  customer_id INT REFERENCES customers(customer_id),
  product_id  INT REFERENCES products(product_id),
  view_ts     TIMESTAMP,
  source      TEXT
);

-- ================================================
-- ================================================


-- 1) GMV per seller and rank by month
WITH item_gmv AS (
  SELECT
    oi.seller_id,
    date_trunc('month', o.order_date) AS month,
    SUM(oi.total_price) AS gmv
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1,2
)
SELECT
  seller_id,
  month,
  gmv,
  RANK() OVER (PARTITION BY month ORDER BY gmv DESC) AS gmv_rank
FROM item_gmv
ORDER BY month, gmv_rank;
-- INSIGHT: Shows monthly top performers and their relative position by GMV.


-- 2) Shipping delay KPIs (avg delay, late% using CASE)
SELECT
  oi.seller_id,
  AVG(EXTRACT(DAY FROM (o.ship_date - o.order_date))) AS avg_ship_delay_days,
  AVG(CASE WHEN o.delivery_date > o.order_date + INTERVAL '6 day' THEN 1.0 ELSE 0.0 END) AS late_delivery_rate
FROM order_items oi
JOIN orders o ON o.order_id = oi.order_id
WHERE o.order_status IN ('delivered','shipped')
GROUP BY oi.seller_id;
-- INSIGHT: Pinpoints sellers with systemic delay problems affecting CX.


-- 3) Return rate & impact on revenue
WITH base AS (
  SELECT
    oi.seller_id,
    COUNT(DISTINCT oi.order_item_id) AS items_sold,
    SUM(oi.total_price) AS gmv
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
ret AS (
  SELECT
    oi.seller_id,
    COUNT(*) AS items_returned,
    SUM(r.refund_amount) AS refunds
  FROM returns r
  JOIN order_items oi ON oi.order_item_id = r.order_item_id
  GROUP BY 1
)
SELECT
  b.seller_id,
  b.items_sold,
  COALESCE(r.items_returned,0) AS items_returned,
  ROUND(COALESCE(r.items_returned,0)::numeric / NULLIF(b.items_sold,0), 4) AS return_rate,
  b.gmv,
  COALESCE(r.refunds,0) AS refund_amount,
  (b.gmv - COALESCE(r.refunds,0)) AS net_gmv_after_returns
FROM base b
LEFT JOIN ret r USING (seller_id)
ORDER BY net_gmv_after_returns DESC;
-- INSIGHT: Quantifies revenue leakage from returns and its impact per seller.


-- 4) Category revenue share with ROLLUP
SELECT
  p.category,
  p.sub_category,
  SUM(oi.total_price) AS revenue
FROM order_items oi
JOIN products p ON p.product_id = oi.product_id
JOIN orders o ON o.order_id = oi.order_id
WHERE o.order_status IN ('delivered','shipped','processing')
GROUP BY ROLLUP (p.category, p.sub_category)
ORDER BY p.category, p.sub_category;
-- INSIGHT: Reveals revenue mix across categories/subcategories and overall total.


-- 5) Top N sellers by revenue within each category (DENSE_RANK)
WITH seller_cat_gmv AS (
  SELECT
    oi.seller_id,
    p.category,
    SUM(oi.total_price) AS gmv
  FROM order_items oi
  JOIN products p ON p.product_id = oi.product_id
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1,2
)
SELECT *
FROM (
  SELECT
    seller_id, category, gmv,
    DENSE_RANK() OVER (PARTITION BY category ORDER BY gmv DESC) AS rnk
  FROM seller_cat_gmv
) t
WHERE rnk <= 5
ORDER BY category, rnk;
-- INSIGHT: Identifies leading sellers per category for targeted programs.


-- 6) Repeat purchase rate (customers with >1 delivered order)
WITH delivered_orders AS (
  SELECT customer_id, COUNT(*) AS cnt
  FROM orders
  WHERE order_status = 'delivered'
  GROUP BY 1
)
SELECT
  ROUND( SUM(CASE WHEN cnt > 1 THEN 1 ELSE 0 END)::numeric / COUNT(*), 4) AS repeat_purchase_rate
FROM delivered_orders;
-- INSIGHT: High-level loyalty indicator across the entire customer base.


-- 7) Monthly cohort retention
WITH first_order AS (
  SELECT
    customer_id,
    MIN(date_trunc('month', order_date)) AS cohort_month
  FROM orders
  WHERE order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
activity AS (
  SELECT
    o.customer_id,
    date_trunc('month', o.order_date) AS active_month
  FROM orders o
  WHERE o.order_status IN ('delivered','shipped','processing')
),
cohort AS (
  SELECT
    f.cohort_month,
    a.active_month,
    COUNT(DISTINCT a.customer_id) AS active_users
  FROM first_order f
  JOIN activity a ON a.customer_id = f.customer_id
  GROUP BY 1,2
),
sizes AS (
  SELECT cohort_month, COUNT(DISTINCT customer_id) AS cohort_size
  FROM first_order
  GROUP BY 1
)
SELECT
  c.cohort_month,
  c.active_month,
  c.active_users,
  s.cohort_size,
  ROUND(c.active_users::numeric / NULLIF(s.cohort_size,0), 4) AS retention
FROM cohort c
JOIN sizes s USING (cohort_month)
ORDER BY cohort_month, active_month;
-- INSIGHT: Shows how well cohorts stick around month over month.


-- 8) Conversion: product views -> orders (parameterized dates)
-- :start_date := '2024-01-01'
-- :end_date   := '2024-12-31'
WITH views AS (
  SELECT product_id, COUNT(*) AS views
  FROM product_views
  WHERE view_ts::date BETWEEN :start_date AND :end_date
  GROUP BY 1
),
purchases AS (
  SELECT oi.product_id, COUNT(DISTINCT oi.order_id) AS orders
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_date BETWEEN :start_date AND :end_date
    AND o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
)
SELECT
  v.product_id,
  v.views,
  COALESCE(p.orders,0) AS orders,
  ROUND(COALESCE(p.orders,0)::numeric / NULLIF(v.views,0), 4) AS conversion_rate
FROM views v
LEFT JOIN purchases p USING (product_id)
ORDER BY conversion_rate DESC NULLS LAST
LIMIT 50;
-- INSIGHT: Highlights products that convert eyeballs into orders most efficiently.


-- 9) Month-over-month seller GMV growth (LAG)
WITH seller_month AS (
  SELECT
    oi.seller_id,
    date_trunc('month', o.order_date) AS month,
    SUM(oi.total_price) AS gmv
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1,2
)
SELECT
  seller_id, month, gmv,
  LAG(gmv) OVER (PARTITION BY seller_id ORDER BY month) AS prev_gmv,
  ROUND( (gmv - LAG(gmv) OVER (PARTITION BY seller_id ORDER BY month)) 
         / NULLIF(LAG(gmv) OVER (PARTITION BY seller_id ORDER BY month),0), 4) AS mom_growth
FROM seller_month
ORDER BY seller_id, month;
-- INSIGHT: Surfaces acceleration/deceleration in seller sales momentum.


-- 10) Seller quartiles by on-time delivery (NTILE)
WITH ontime AS (
  SELECT
    oi.seller_id,
    AVG(CASE WHEN o.delivery_date <= o.order_date + INTERVAL '6 day' THEN 1.0 ELSE 0.0 END) AS ontime_rate
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped')
  GROUP BY 1
)
SELECT
  seller_id, ontime_rate,
  NTILE(4) OVER (ORDER BY ontime_rate DESC) AS ontime_quartile
FROM ontime;
-- INSIGHT: Segments sellers by delivery reliability for ops prioritization.


-- 11) Dynamic monthly pivot: seller performance by month (FILTER)
SELECT
  seller_id,
  SUM(oi.total_price) FILTER (WHERE date_trunc('month', o.order_date) = date_trunc('month', CURRENT_DATE) - INTERVAL '2 month') AS gmv_m2,
  SUM(oi.total_price) FILTER (WHERE date_trunc('month', o.order_date) = date_trunc('month', CURRENT_DATE) - INTERVAL '1 month') AS gmv_m1,
  SUM(oi.total_price) FILTER (WHERE date_trunc('month', o.order_date) = date_trunc('month', CURRENT_DATE)) AS gmv_m0
FROM order_items oi
JOIN orders o ON o.order_id = oi.order_id
GROUP BY seller_id
ORDER BY gmv_m0 DESC NULLS LAST;
-- INSIGHT: Quick 3-month panel per seller for dashboard cards.


-- 12) Seller health score (weighted composite)
WITH kpis AS (
  SELECT
    s.seller_id,
    COALESCE(AVG(CASE WHEN o.delivery_date <= o.order_date + INTERVAL '6 day' THEN 1.0 ELSE 0.0 END),0) AS ontime_rate,
    COALESCE(AVG(rating),0) AS avg_rating,
    COALESCE(SUM(oi.total_price) / NULLIF(SUM(oi.quantity*oi.unit_price),0), 1.0) AS realized_revenue_ratio
  FROM sellers s
  LEFT JOIN order_items oi ON oi.seller_id = s.seller_id
  LEFT JOIN orders o ON o.order_id = oi.order_id
  LEFT JOIN reviews rv ON rv.order_id = o.order_id
  GROUP BY s.seller_id
),
returns_kpi AS (
  SELECT
    oi.seller_id,
    COALESCE(COUNT(r.return_id)::numeric / NULLIF(COUNT(oi.order_item_id),0), 0) AS return_rate
  FROM order_items oi
  LEFT JOIN returns r ON r.order_item_id = oi.order_item_id
  GROUP BY 1
)
SELECT
  k.seller_id,
  ROUND( 0.4*k.ontime_rate + 0.3*(k.avg_rating/5.0) + 0.2*k.realized_revenue_ratio + 0.1*(1 - COALESCE(r.return_rate,0)), 4) AS health_score
FROM kpis k
LEFT JOIN returns_kpi r USING (seller_id)
ORDER BY health_score DESC;
-- INSIGHT: Single score to rank seller quality for catalog and ads boost.


-- 13) Customer LTV proxy (12-month rolling GMV)
WITH cust_month AS (
  SELECT
    o.customer_id,
    date_trunc('month', o.order_date) AS month,
    SUM(oi.total_price) AS gmv
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1,2
),
rolling AS (
  SELECT
    customer_id,
    month,
    SUM(gmv) OVER (
      PARTITION BY customer_id
      ORDER BY month
      ROWS BETWEEN 11 PRECEDING AND CURRENT ROW
    ) AS gmv_12m
  FROM cust_month
)
SELECT * FROM rolling
ORDER BY customer_id, month;
-- INSIGHT: Approximates dynamic LTV for CRM and lookalike modeling.


-- 14) Fraud/Anomaly: unusually high refund ratio
WITH seller_refunds AS (
  SELECT
    oi.seller_id,
    SUM(oi.total_price) AS gmv,
    COALESCE(SUM(r.refund_amount),0) AS refunds
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  LEFT JOIN returns r ON r.order_item_id = oi.order_item_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
)
SELECT seller_id, gmv, refunds,
       ROUND(refunds/NULLIF(gmv,0),4) AS refund_ratio
FROM seller_refunds
WHERE COALESCE(refunds,0) / NULLIF(gmv,0) > 0.15
ORDER BY refund_ratio DESC;
-- INSIGHT: Flags sellers likely causing abuse/quality issues (>15% refunds).


-- 15) Daily revenue Z-score anomalies
WITH daily_rev AS (
  SELECT o.order_date::date AS order_date, SUM(oi.total_price) AS revenue
  FROM orders o
  JOIN order_items oi ON o.order_id = oi.order_id
  GROUP BY 1
)
SELECT order_date, revenue,
       (revenue - AVG(revenue) OVER()) / NULLIF(STDDEV(revenue) OVER(),0) AS z_score
FROM daily_rev
WHERE ABS((revenue - AVG(revenue) OVER()) / NULLIF(STDDEV(revenue) OVER(),0)) > 2
ORDER BY order_date;
-- INSIGHT: Detects abnormal spikes/dips for incident review or promos backtest.



-- 16) Churn detection: active last month but not this month
WITH months AS (
  SELECT date_trunc('month', CURRENT_DATE) AS m0,
         date_trunc('month', CURRENT_DATE) - INTERVAL '1 month' AS m1
),
m1_active AS (
  SELECT DISTINCT o.customer_id
  FROM orders o, months
  WHERE o.order_status IN ('delivered','shipped','processing')
    AND date_trunc('month', o.order_date) = (SELECT m1 FROM months)
),
m0_active AS (
  SELECT DISTINCT o.customer_id
  FROM orders o, months
  WHERE o.order_status IN ('delivered','shipped','processing')
    AND date_trunc('month', o.order_date) = (SELECT m0 FROM months)
)
SELECT customer_id
FROM m1_active
EXCEPT
SELECT customer_id FROM m0_active;
-- INSIGHT: List of customers who lapsed this month vs last — target for win-back.


-- 17) Pareto analysis: cumulative GMV contribution by customer
WITH cust_rev AS (
  SELECT o.customer_id, SUM(oi.total_price) AS gmv
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
ranked AS (
  SELECT
    customer_id,
    gmv,
    RANK() OVER (ORDER BY gmv DESC) AS rnk,
    SUM(gmv) OVER () AS total_gmv,
    SUM(gmv) OVER (ORDER BY gmv DESC) AS running_gmv
  FROM cust_rev
)
SELECT
  customer_id,
  gmv,
  ROUND(running_gmv/NULLIF(total_gmv,0),4) AS cumulative_share
FROM ranked
ORDER BY rnk
LIMIT 1000;
-- INSIGHT: See how quickly revenue concentrates; check if top ~20% customers drive ~80% GMV.


-- 18) RFM scoring (quantile-based)
WITH base AS (
  SELECT
    c.customer_id,
    MAX(o.order_date) AS last_order_date,
    COUNT(DISTINCT o.order_id) AS frequency,
    SUM(oi.total_price) AS monetary
  FROM customers c
  LEFT JOIN orders o ON o.customer_id = c.customer_id AND o.order_status IN ('delivered','shipped','processing')
  LEFT JOIN order_items oi ON oi.order_id = o.order_id
  GROUP BY 1
),
scores AS (
  SELECT
    customer_id,
    DATE_PART('day', CURRENT_DATE - last_order_date) AS recency_days,
    frequency,
    monetary,
    NTILE(5) OVER (ORDER BY DATE_PART('day', CURRENT_DATE - last_order_date) ASC NULLS LAST) AS R,  -- recent is better
    NTILE(5) OVER (ORDER BY frequency DESC NULLS LAST) AS F,
    NTILE(5) OVER (ORDER BY monetary DESC NULLS LAST) AS M
  FROM base
)
SELECT customer_id, recency_days, frequency, monetary, (R::text||F::text||M::text) AS rfm
FROM scores
ORDER BY R DESC, F DESC, M DESC NULLS LAST;
-- INSIGHT: Segments customers for CRM (e.g., 555 = best; 155 = new; 515 = whales with low freq).


-- 19) Seller revenue volatility (stability risk)
WITH month_gmv AS (
  SELECT oi.seller_id, date_trunc('month', o.order_date) AS mon, SUM(oi.total_price) AS gmv
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1,2
),
stats AS (
  SELECT
    seller_id,
    AVG(gmv) AS avg_gmv,
    STDDEV(gmv) AS sd_gmv
  FROM month_gmv
  GROUP BY 1
)
SELECT
  seller_id,
  avg_gmv,
  sd_gmv,
  ROUND(sd_gmv/NULLIF(avg_gmv,0),4) AS coeff_variation
FROM stats
ORDER BY coeff_variation DESC NULLS LAST;
-- INSIGHT: High CV indicates unstable performance (forecast risk, inventory caution).


--20) Category switching behavior: first vs later category
WITH first_cat AS (
  SELECT
    o.customer_id,
    (ARRAY_AGG(p.category ORDER BY o.order_date ASC))[1] AS first_category
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  JOIN products p ON p.product_id = oi.product_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
later AS (
  SELECT DISTINCT o.customer_id, p.category
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  JOIN products p ON p.product_id = oi.product_id
  WHERE o.order_status IN ('delivered','shipped','processing')
)
SELECT
  fc.first_category,
  ROUND(AVG(CASE WHEN l.category <> fc.first_category THEN 1.0 ELSE 0.0 END),4) AS switch_rate
FROM first_cat fc
JOIN later l ON l.customer_id = fc.customer_id
GROUP BY fc.first_category
ORDER BY switch_rate DESC;
-- INSIGHT: Finds categories where customers diversify vs stay loyal.


-- 21) Seasonal demand index (current month vs historical)
WITH hist AS (
  SELECT
    DATE_PART('month', o.order_date)::int AS m,
    AVG(oi.total_price) AS avg_monthly_rev
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
curr AS (
  SELECT DATE_PART('month', CURRENT_DATE)::int AS m_now,
         SUM(oi.total_price) AS curr_month_rev
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
    AND date_trunc('month', o.order_date) = date_trunc('month', CURRENT_DATE)
)
SELECT
  curr.curr_month_rev,
  hist.avg_monthly_rev,
  ROUND(curr.curr_month_rev/NULLIF(hist.avg_monthly_rev,0),3) AS seasonality_index
FROM curr
JOIN hist ON hist.m = curr.m_now;
-- INSIGHT: >1 means current month is above typical seasonal level; <1 below trend.


-- 22) Product co-purchase (market-basket) with support & lift
WITH baskets AS (
  SELECT o.order_id, ARRAY_AGG(DISTINCT oi.product_id) AS prods
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
pairs AS (
  SELECT
    b.order_id,
    LEAST(p1,p2) AS a,
    GREATEST(p1,p2) AS b
  FROM baskets b,
  LATERAL UNNEST(b.prods) p1,
  LATERAL UNNEST(b.prods) p2
  WHERE p1 < p2
),
counts AS (
  SELECT
    a, b,
    COUNT(DISTINCT order_id) AS pair_orders
  FROM pairs
  GROUP BY 1,2
),
prod_counts AS (
  SELECT oi.product_id, COUNT(DISTINCT oi.order_id) AS orders_cnt
  FROM order_items oi
  JOIN orders o ON o.order_id = oi.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1
),
total_orders AS (
  SELECT COUNT(DISTINCT order_id) AS n_orders
  FROM orders
  WHERE order_status IN ('delivered','shipped','processing')
)
SELECT
  c.a AS product_a,
  c.b AS product_b,
  c.pair_orders,
  ROUND(c.pair_orders::numeric/NULLIF(t.n_orders,0),4) AS support,
  ROUND(c.pair_orders::numeric/NULLIF(pa.orders_cnt,0),4) AS confidence_a_to_b,
  ROUND( (c.pair_orders::numeric/NULLIF(t.n_orders,0)) /
         ((pa.orders_cnt::numeric/NULLIF(t.n_orders,0)) * (pb.orders_cnt::numeric/NULLIF(t.n_orders,0))), 4) AS lift
FROM counts c
JOIN prod_counts pa ON pa.product_id = c.a
JOIN prod_counts pb ON pb.product_id = c.b
JOIN total_orders t ON TRUE
ORDER BY lift DESC NULLS LAST
LIMIT 50;
-- INSIGHT: High-lift pairs are strong cross-sell bundles for recommendations.


-- 23) Carrier on-time performance with Wilson lower bound (95%)
WITH stats AS (
  SELECT
    o.shipping_carrier,
    COUNT(*) AS n,
    AVG(CASE WHEN o.delivery_date <= o.order_date + INTERVAL '6 day' THEN 1.0 ELSE 0.0 END) AS p
  FROM orders o
  WHERE o.order_status IN ('delivered','shipped')
  GROUP BY 1
)
SELECT
  shipping_carrier,
  n,
  ROUND(p,4) AS ontime_rate,
  -- Wilson lower bound ~ p' = (p + z^2/(2n) - z*sqrt((p(1-p)+z^2/(4n))/n)) / (1 + z^2/n), z=1.96
  ROUND( (p + (1.96*1.96)/(2*n) - 1.96*sqrt((p*(1-p) + (1.96*1.96)/(4*n))/n)) / (1 + (1.96*1.96)/n), 4) AS ontime_lb95
FROM stats
ORDER BY ontime_lb95 DESC;
-- INSIGHT: Rank carriers by conservative on-time estimates (sample-size adjusted).


-- 24) View-to-purchase lag: median days from first view to first order per product
WITH first_view AS (
  SELECT
    pv.customer_id,
    pv.product_id,
    MIN(pv.view_ts::date) AS first_view_date
  FROM product_views pv
  GROUP BY 1,2
),
first_buy AS (
  SELECT
    o.customer_id,
    oi.product_id,
    MIN(o.order_date) AS first_order_date
  FROM orders o
  JOIN order_items oi ON oi.order_id = o.order_id
  WHERE o.order_status IN ('delivered','shipped','processing')
  GROUP BY 1,2
),
joined AS (
  SELECT
    fv.product_id,
    fv.customer_id,
    fb.first_order_date - fv.first_view_date AS lag_days
  FROM first_view fv
  JOIN first_buy fb
    ON fb.customer_id = fv.customer_id AND fb.product_id = fv.product_id
  WHERE fb.first_order_date >= fv.first_view_date
)
SELECT
  product_id,
  PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY lag_days) AS median_lag_days,
  COUNT(*) AS sample_size
FROM joined
GROUP BY product_id
HAVING COUNT(*) >= 20
ORDER BY median_lag_days ASC NULLS LAST
LIMIT 100;
-- INSIGHT: Products with short median lag convert quickly; long lag suggests nurture or price sensitivity.
