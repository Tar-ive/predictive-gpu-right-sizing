-- Phase 4 robustness checks: session setup
-- Run once per Snowsight worksheet session before the other files.
-- Requires the Phase 0-3 tables in ASI_TRACE.ANALYSIS (SERVING_PH, POD_RULE, ARRIVALS, ...).

USE WAREHOUSE ASI_WH;
USE SCHEMA ASI_TRACE.ANALYSIS;

SET train_last   = 170;    -- rule built on days 158-170, tested on 171-184
SET headroom     = 0.20;
SET min_wl_hours = 24;
SET k            = 12;     -- CPU cores a new pod needs per GPU (measured: 12.5 for serving pods)

-- Heavy queries in 01 and 02 switch the warehouse to SMALL and back.
-- Check at the end:  SHOW WAREHOUSES LIKE 'ASI_WH';  -> size X-Small, auto_suspend 60
