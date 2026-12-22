
# Change Log

All notable changes to this project will be documented in this file. The format is based on [Keep a Changelog](https://keepachangelog.com), and this project adheres to [Semantic Versioning](https://semver.org).

## [1.0.1] - 2026-12-14

- Renamed Raet to Youforce
- Updated Logo and Icon to Youforce
- Updated GitHub workflows to the shared Tools4everBV workflows

## [1.0.0] - 2026-01-16

This is the first official release of _HelloID-Conn-Prov-Target-Visma-Raet-Youforce-Person-Extensions_. This release enables provisioning and correlation of Person Extensions in Visma Raet Youforce via HelloID Provisioning target systems.

### Added

- PowerShell scripts for create, update, delete, and import operations on Person Extensions in Visma Raet Youforce
- Import script (`import.ps1`) for querying all persons with extension data for HelloID import and reconciliation
- Correlation logic to match existing accounts using configurable fields
- Retrieval and update of Person Extension attributes via API
- Null-safe initialization of Person Extension attributes to avoid missing properties
- Robust error handling and friendly error messages in audit logs
- Generic helper functions (`Resolve-Visma-Raet-YouforceError`, `New-Visma-Raet-YouforceSession`) reusable across all lifecycle scripts
- `Invoke-YouforceWebRequestList` function for paginated API queries with automatic token renewal, rate limiting (601ms delays), and retry logic
- Reconciliation support in delete script - skips delete operations when triggered by reconciliation
- Batch querying of person extensions for optimal performance (single API call instead of per-person queries)
- API rate limit compliance with 100 requests per minute maximum
- Automatic retry mechanism for "Too Many Requests" and timeout errors (up to 3 attempts)
- Field mapping configuration using "-" (dash) for delete actions due to API constraints
- Configuration and field mapping via JSON files
- Comprehensive audit logging for all provisioning operations

### Changed

### Deprecated

### Removed