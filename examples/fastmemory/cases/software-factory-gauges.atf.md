# Software Factory Gauge Memory (example: payments service)

## [ID: G_unit_refund]
**Action:** Gauge_Unit_Refund_Amount
**Input:** {Pull_Request}
**Logic:** Unit tests check that a refund never exceeds the captured amount and that partial refunds sum correctly.
**Data_Connections:** [refund], [payment], [ledger]
**Access:** Role_Agent
**Events:** Trigger_On_Refund_Modify

## [ID: G_prop_ledger]
**Action:** Gauge_Property_Ledger_Balance
**Input:** {Pull_Request}
**Logic:** Property-based test: for any sequence of captures and refunds the ledger balance equals the sum of entries.
**Data_Connections:** [ledger], [refund], [capture]
**Access:** Role_Agent
**Events:** Trigger_On_Ledger_Modify

## [ID: G_types_money]
**Action:** Gauge_Type_Check_Money
**Input:** {Pull_Request}
**Logic:** Type checker rejects arithmetic that mixes Money with plain integers or floats.
**Data_Connections:** [money], [payment], [refund]
**Access:** Role_Agent
**Events:** Trigger_On_Money_Modify

## [ID: G_contract_psp]
**Action:** Gauge_Contract_Payment_Provider
**Input:** {Pull_Request}
**Logic:** Consumer contract test pins the request and response shape of the payment provider API.
**Data_Connections:** [payment], [provider], [webhook]
**Access:** Role_Agent
**Events:** Trigger_On_Provider_Modify

## [ID: G_contract_webhook]
**Action:** Gauge_Contract_Webhook_Signature
**Input:** {Pull_Request}
**Logic:** Webhook handler must reject a payload whose signature does not verify; replayed payloads are rejected by id.
**Data_Connections:** [webhook], [signature], [provider]
**Access:** Role_Agent
**Events:** Trigger_On_Webhook_Modify

## [ID: G_migration_check]
**Action:** Gauge_Schema_Migration_Reversible
**Input:** {Pull_Request}
**Logic:** Every schema migration runs forward and backward on a copy of the ledger tables before merge.
**Data_Connections:** [schema], [ledger], [migration]
**Access:** Role_Agent
**Events:** Trigger_On_Schema_Modify

## [ID: G_build_gate]
**Action:** Gauge_Build_Gate
**Input:** {Pull_Request}
**Logic:** The build blocks the merge on any failing gauge; no human override in the per-change path.
**Data_Connections:** [build], [merge], [pipeline]
**Access:** Role_Agent
**Events:** Trigger_On_Pipeline_Modify

## [ID: G_secrets_scan]
**Action:** Gauge_Secrets_Scan
**Input:** {Pull_Request}
**Logic:** Scan rejects any commit that adds a credential, key or token pattern.
**Data_Connections:** [secrets], [pipeline], [merge]
**Access:** Role_Agent
**Events:** Trigger_On_Secrets_Modify

## [ID: G_sbom_licence]
**Action:** Gauge_Dependency_Licence
**Input:** {Pull_Request}
**Logic:** New dependencies must carry an allowed licence and a pinned version in the lock file.
**Data_Connections:** [dependency], [licence], [lockfile]
**Access:** Role_Agent
**Events:** Trigger_On_Dependency_Modify

## [ID: G_perf_budget]
**Action:** Gauge_Latency_Budget
**Input:** {Pull_Request}
**Logic:** Benchmark gate fails if refund p95 latency grows more than ten percent over the last release.
**Data_Connections:** [latency], [refund], [benchmark]
**Access:** Role_Agent
**Events:** Trigger_On_Latency_Modify

## [ID: G_idempotency]
**Action:** Gauge_Idempotency_Key
**Input:** {Pull_Request}
**Logic:** Replaying the same refund request with the same idempotency key creates exactly one ledger entry.
**Data_Connections:** [idempotency], [refund], [ledger]
**Access:** Role_Agent
**Events:** Trigger_On_Refund_Modify

## [ID: G_currency_round]
**Action:** Gauge_Currency_Rounding
**Input:** {Pull_Request}
**Logic:** Rounding of minor units follows the currency table; zero-decimal currencies are never divided by one hundred.
**Data_Connections:** [currency], [money], [rounding]
**Access:** Role_Agent
**Events:** Trigger_On_Money_Modify

## [ID: S_refund_policy]
**Action:** Spec_Refund_Policy
**Input:** {Specification}
**Logic:** Humans write the refund policy: who may refund, the limits and the time window. Gauges are derived from it.
**Data_Connections:** [refund], [policy], [specification]
**Access:** Role_Owner
**Events:** Trigger_On_Policy_Modify

## [ID: S_novel_case]
**Action:** Adjudicate_Novel_Case
**Input:** {Escalation}
**Logic:** A genuinely new failure class is adjudicated by a human once, then written down as a new gauge.
**Data_Connections:** [escalation], [specification], [gauge]
**Access:** Role_Owner
**Events:** Trigger_On_Escalation_Modify

## [ID: D_escape_0412]
**Action:** Defect_Escape_Double_Refund
**Input:** {Incident}
**Logic:** A retried refund created two ledger entries. Closed by adding the idempotency gauge, not a ticket.
**Data_Connections:** [refund], [idempotency], [incident]
**Access:** Role_Agent
**Events:** Trigger_On_Incident_Modify

## [ID: D_escape_0519]
**Action:** Defect_Escape_Yen_Rounding
**Input:** {Incident}
**Logic:** Japanese yen amounts were divided by one hundred. Closed by adding the currency rounding gauge.
**Data_Connections:** [currency], [rounding], [incident]
**Access:** Role_Agent
**Events:** Trigger_On_Incident_Modify

## [ID: D_escape_0603]
**Action:** Defect_Escape_Unsigned_Webhook
**Input:** {Incident}
**Logic:** An unsigned webhook was accepted in staging. Closed by adding the webhook signature contract gauge.
**Data_Connections:** [webhook], [signature], [incident]
**Access:** Role_Agent
**Events:** Trigger_On_Incident_Modify

## [ID: A_agent_refund]
**Action:** Agent_Change_Refund_Service
**Input:** {Task}
**Logic:** A coding agent changes the refund service; the gauges that touch refund, ledger and idempotency run on its pull request.
**Data_Connections:** [refund], [agent], [pipeline]
**Access:** Role_Agent
**Events:** Trigger_On_Refund_Modify
