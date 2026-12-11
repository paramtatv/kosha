# Support Agent Memory with Access Rules (example: subscription business)

## [ID: P_refund_window]
**Action:** Policy_Refund_Window
**Input:** {Ticket}
**Logic:** Customers may get a full refund within fourteen days of the first charge; after that only pro-rated credit is offered.
**Data_Connections:** [refund], [charge], [credit]
**Access:** Role_Support
**Events:** Trigger_On_Refund_Request

## [ID: P_refund_over_limit]
**Action:** Policy_Refund_Over_Limit
**Input:** {Ticket}
**Logic:** Refunds above five hundred dollars must be approved by a finance manager before they are issued.
**Data_Connections:** [refund], [approval], [limit]
**Access:** Role_Finance
**Events:** Trigger_On_Refund_Request

## [ID: P_chargeback]
**Action:** Policy_Chargeback_Response
**Input:** {Dispute}
**Logic:** A chargeback is answered with the signed order, usage logs and the refund policy shown at checkout.
**Data_Connections:** [chargeback], [usage], [refund]
**Access:** Role_Finance
**Events:** Trigger_On_Dispute

## [ID: P_cancel]
**Action:** Policy_Cancel_Subscription
**Input:** {Ticket}
**Logic:** Cancellation stops renewal at the end of the paid period; data is kept for thirty days, then deleted.
**Data_Connections:** [subscription], [renewal], [retention]
**Access:** Role_Support
**Events:** Trigger_On_Cancel

## [ID: P_data_export]
**Action:** Policy_Data_Export
**Input:** {Ticket}
**Logic:** Customers may export all their data as a zip archive at any time from account settings.
**Data_Connections:** [export], [account], [retention]
**Access:** Role_Support
**Events:** Trigger_On_Export

## [ID: P_data_delete]
**Action:** Policy_Data_Deletion_Request
**Input:** {Privacy_Request}
**Logic:** A deletion request is verified by email, completed within thirty days and confirmed in writing.
**Data_Connections:** [deletion], [account], [privacy]
**Access:** Role_Privacy
**Events:** Trigger_On_Privacy_Request

## [ID: P_invoice]
**Action:** Policy_Invoice_Correction
**Input:** {Ticket}
**Logic:** Invoice address or tax number corrections are allowed for the current and previous month only.
**Data_Connections:** [invoice], [tax], [account]
**Access:** Role_Finance
**Events:** Trigger_On_Invoice_Change

## [ID: P_outage_credit]
**Action:** Policy_Outage_Credit
**Input:** {Incident}
**Logic:** An outage longer than four hours earns every affected customer a credit of one day per hour of downtime.
**Data_Connections:** [outage], [credit], [subscription]
**Access:** Role_Support
**Events:** Trigger_On_Outage

## [ID: P_password_reset]
**Action:** Policy_Password_Reset
**Input:** {Ticket}
**Logic:** Support never sets a password; it sends a reset link to the verified email on the account.
**Data_Connections:** [password], [account], [verification]
**Access:** Role_Support
**Events:** Trigger_On_Reset

## [ID: P_account_takeover]
**Action:** Policy_Account_Takeover
**Input:** {Security_Report}
**Logic:** On a suspected takeover, sessions are revoked, the account is locked and the security team is paged.
**Data_Connections:** [account], [session], [verification]
**Access:** Role_Security
**Events:** Trigger_On_Security_Report

## [ID: P_plan_upgrade]
**Action:** Policy_Plan_Upgrade
**Input:** {Ticket}
**Logic:** Upgrades take effect immediately and the difference is charged pro rata for the rest of the period.
**Data_Connections:** [subscription], [charge], [upgrade]
**Access:** Role_Support
**Events:** Trigger_On_Upgrade

## [ID: P_tax_exempt]
**Action:** Policy_Tax_Exemption
**Input:** {Ticket}
**Logic:** Tax exemption needs a valid certificate on file before the next invoice is issued.
**Data_Connections:** [tax], [invoice], [certificate]
**Access:** Role_Finance
**Events:** Trigger_On_Invoice_Change
