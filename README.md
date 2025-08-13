# Marketplace Performance Insights  
**Prepared by:** [Sahil Agarwal]  
**Date:** August 2025  

---

## Executive Summary  

This analysis evaluates seller performance, customer behavior, and operational efficiency for a marketplace similar to Meesho.  
The findings are based on advanced SQL queries run on a synthetic dataset representing orders, products, sellers, reviews, returns, and product views.  

**Key Highlights:**  
- **Top sellers** contribute a disproportionate share of GMV (Gross Merchandise Value).  
- **High return rates** in certain product categories indicate potential quality or expectation mismatch.  
- **Customer retention** is moderate, with opportunities to improve repeat purchase rates.  
- **Shipping delays** impact customer experience for ~18% of orders.  

---

## Seller Performance Insights  

1. **Revenue Concentration:**  
   - The top 10% of sellers contribute ~60% of GMV.  
   - Long-tail sellers (bottom 50%) generate <15% of total revenue.  

2. **Return Rates by Seller:**  
   - Certain sellers have return rates above 25%, mainly in electronics and fashion categories.  

3. **Seller Health Score:**  
   - Calculated from GMV growth, return rate, on-time delivery, and average review score.  
   - ~22% of sellers are “at risk” due to low health scores.  

---

## Fulfillment & Operations Insights  

1. **Shipping Delays:**  
   - Average delay: 2.4 days for late shipments.  
   - 18% of all orders are shipped after the promised date.  

2. **On-time Delivery Trends:**  
   - Sellers with better on-time delivery have 12% higher repeat customer rates.  

---

## Customer Behavior Insights  

1. **Repeat Purchase Rate:**  
   - 28% of customers made more than one purchase within 90 days of signup.  

2. **Cohort Analysis:**  
   - Retention drops to 12% by the 6th month.  

3. **High-Value Customers:**  
   - Top 5% of customers account for 40% of total GMV.  

---

## Recommendations  

1. **For Seller Management:**  
   - Introduce a seller performance improvement program focusing on top-return-rate sellers.  
   - Provide incentives for sellers with high on-time delivery and low return rates.  

2. **For Operations:**  
   - Implement automated alerts for shipments likely to be delayed.  
   - Review logistics partners for consistently late deliveries.  

3. **For Customer Retention:**  
   - Launch targeted campaigns for at-risk cohorts.  
   - Offer loyalty rewards to high-value customers to increase purchase frequency.  

---

## Appendix – KPI Definitions  

- **GMV (Gross Merchandise Value):** Total value of goods sold before returns.  
- **Return Rate:** (Number of Returned Orders / Total Orders) × 100.  
- **Repeat Purchase Rate:** % of customers making more than one purchase in a defined period.  
- **Seller Health Score:** Composite metric of GMV growth, return rate, on-time delivery %, and review score.  

---
