# Source coverage

Base revision [10db2c1f42](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/10db2c1f42933198c5b9d9fdd89fd58b1001a649/src).
The SHA-256 digest of the sorted Solidity sources and imports is `ea980d5d1ca945dccf46542d65c183e86ed9df69fee0087f6a9d92127b70e880`.

142 files, 570 public or external write declarations, 474 read declarations and 216 public fields.

Every public or external body has a direct reference by file and function name. Writes include constructors and public library functions. Reads are pure or view functions. Each overload counts separately. A name can refer to several bodies. Public fields include constants and are counted separately from explicit functions. Internal includes private functions and modifiers. Interface declarations without bodies and inherited dependency functions do not enter the body counts.

Of 1759 function and modifier bodies, 1364 have a direct catalogue reference, 326 have a static reference path from one and 69 are listed below.
These are navigation checks. Neither a reference nor an entry in a chapter proves a body correct.

| Solidity source | Writes | Reads | Public fields | Internal | Catalogue chapters or scope |
|---|---:|---:|---:|---:|---|
| [CertificateImageBuilder](../src/CertificateImageBuilder.sol) | 0 | 0 | 0 | 19 | [periphery](catalog/periphery.md) |
| [CertificateImageBuilderContract](../src/CertificateImageBuilderContract.sol) | 0 | 1 | 0 | 0 | [periphery](catalog/periphery.md) |
| [CertificateImageContentBuilder](../src/CertificateImageContentBuilder.sol) | 0 | 1 | 0 | 25 | [periphery](catalog/periphery.md) |
| [CertificateUriBuilder](../src/CertificateUriBuilder.sol) | 3 | 20 | 1 | 16 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [CyberAgreementRegistry](../src/CyberAgreementRegistry.sol) | 23 | 22 | 14 | 21 | [agreements](catalog/agreements.md), [authority](catalog/authority.md) |
| [CyberCorp](../src/CyberCorp.sol) | 16 | 4 | 17 | 4 | [authority](catalog/authority.md) |
| [CyberCorpConstants](../src/CyberCorpConstants.sol) | 0 | 0 | 0 | 0 | Data definitions |
| [CyberCorpFactory](../src/CyberCorpFactory.sol) | 13 | 1 | 11 | 3 | [authority](catalog/authority.md) |
| [CyberCorpSingleFactory](../src/CyberCorpSingleFactory.sol) | 4 | 4 | 0 | 2 | [authority](catalog/authority.md) |
| [CyberScrip](../src/CyberScrip.sol) | 12 | 14 | 1 | 4 | [authority](catalog/authority.md), [issuance](catalog/issuance.md) |
| [CyberShares](../src/CyberShares.sol) | 16 | 7 | 0 | 7 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [DealManager](../src/DealManager.sol) | 35 | 17 | 2 | 1 | [authority](catalog/authority.md), [deals](catalog/deals.md) |
| [DealManagerFactory](../src/DealManagerFactory.sol) | 10 | 13 | 0 | 2 | [authority](catalog/authority.md) |
| [DealManagerWithMigration](../src/DealManagerWithMigration.sol) | 1 | 0 | 1 | 0 | [authority](catalog/authority.md) |
| [HolderLimitTracker](../src/HolderLimitTracker.sol) | 11 | 10 | 0 | 14 | [authority](catalog/authority.md), [holders](catalog/holders.md) |
| [IssuanceManager](../src/IssuanceManager.sol) | 27 | 24 | 1 | 4 | [authority](catalog/authority.md), [issuance](catalog/issuance.md) |
| [IssuanceManagerFactory](../src/IssuanceManagerFactory.sol) | 6 | 6 | 0 | 2 | [authority](catalog/authority.md) |
| [IssuanceManagerWithMigration](../src/IssuanceManagerWithMigration.sol) | 0 | 0 | 0 | 0 | Commented out |
| [LedgerEntryToken](../src/LedgerEntryToken.sol) | 44 | 41 | 1 | 5 | [authority](catalog/authority.md), [certificates](catalog/certificates.md), [holders](catalog/holders.md), [periphery](catalog/periphery.md) |
| [MetaDAOFactory](../src/MetaDAOFactory.sol) | 19 | 1 | 15 | 1 | [authority](catalog/authority.md) |
| [ParentCoFactory](../src/ParentCoFactory.sol) | 15 | 2 | 17 | 2 | [authority](catalog/authority.md) |
| [PaymentAgreementFinalizer](../src/PaymentAgreementFinalizer.sol) | 18 | 10 | 12 | 16 | [agreements](catalog/agreements.md) |
| [PumpCorpFactory](../src/PumpCorpFactory.sol) | 13 | 1 | 7 | 4 | [authority](catalog/authority.md) |
| [RoundManager](../src/RoundManager.sol) | 23 | 14 | 2 | 5 | [authority](catalog/authority.md), [deals](catalog/deals.md), [rounds](catalog/rounds.md) |
| [RoundManagerFactory](../src/RoundManagerFactory.sol) | 8 | 9 | 0 | 2 | [authority](catalog/authority.md), [rounds](catalog/rounds.md) |
| [SafeCertificateConverter](../src/converters/SafeCertificateConverter.sol) | 0 | 1 | 0 | 0 | [periphery](catalog/periphery.md) |
| [LeXcheXBadgeRender](../src/creds/LeXcheXBadgeRender.sol) | 0 | 1 | 0 | 10 | [periphery](catalog/periphery.md) |
| [lexchex](../src/creds/lexchex.sol) | 6 | 8 | 0 | 10 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [lexchexBadge](../src/creds/lexchexBadge.sol) | 9 | 28 | 1 | 8 | [authority](catalog/authority.md), [certificates](catalog/certificates.md), [credentials](catalog/credentials.md), [periphery](catalog/periphery.md) |
| [lexchexMinter](../src/creds/lexchexMinter.sol) | 10 | 0 | 10 | 5 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [lexchexBadgeStorage](../src/creds/storage/lexchexBadgeStorage.sol) | 0 | 0 | 0 | 9 | [credentials](catalog/credentials.md) |
| [lexchexStorage](../src/creds/storage/lexchexStorage.sol) | 0 | 0 | 0 | 8 | [credentials](catalog/credentials.md) |
| [RoundManagerUpgradeHelper](../src/helpers/RoundManagerUpgradeHelper.sol) | 2 | 0 | 2 | 0 | [authority](catalog/authority.md) |
| [BaseTransferHook](../src/hooks/transfer/BaseTransferHook.sol) | 1 | 2 | 1 | 1 | [periphery](catalog/periphery.md) |
| [WhitelistTransferHook](../src/hooks/transfer/WhitelistTransferHook.sol) | 3 | 0 | 1 | 1 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [MetalexIssuerFeeHook](../src/hooks/uniswap/MetalexIssuerFeeHook.sol) | 7 | 1 | 7 | 4 | [periphery](catalog/periphery.md) |
| [FeeTypes](../src/interfaces/FeeTypes.sol) | 0 | 0 | 0 | 0 | Data definitions |
| [IAuthAdapter](../src/interfaces/IAuthAdapter.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICertificateConverter](../src/interfaces/ICertificateConverter.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICertificateImageBuilder](../src/interfaces/ICertificateImageBuilder.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICondition](../src/interfaces/ICondition.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICredentialQueryHook](../src/interfaces/ICredentialQueryHook.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICyberAgreementRegistry](../src/interfaces/ICyberAgreementRegistry.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICyberCorp](../src/interfaces/ICyberCorp.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICyberCorpSingleFactory](../src/interfaces/ICyberCorpSingleFactory.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICyberScrip](../src/interfaces/ICyberScrip.sol) | 0 | 0 | 0 | 0 | Interface |
| [IDealManager](../src/interfaces/IDealManager.sol) | 0 | 0 | 0 | 0 | Interface |
| [IDealManagerFactory](../src/interfaces/IDealManagerFactory.sol) | 0 | 0 | 0 | 0 | Interface |
| [IDealManagerStorage](../src/interfaces/IDealManagerStorage.sol) | 0 | 0 | 0 | 0 | Interface |
| [IERC5484](../src/interfaces/IERC5484.sol) | 0 | 0 | 0 | 0 | Interface |
| [IHolderLimitTracker](../src/interfaces/IHolderLimitTracker.sol) | 0 | 0 | 0 | 0 | Interface |
| [IIssuanceManager](../src/interfaces/IIssuanceManager.sol) | 0 | 0 | 0 | 0 | Interface |
| [IIssuanceManagerFactory](../src/interfaces/IIssuanceManagerFactory.sol) | 0 | 0 | 0 | 0 | Interface |
| [ILedgerEntryToken](../src/interfaces/ILedgerEntryToken.sol) | 0 | 0 | 0 | 0 | Interface |
| [ILexChex](../src/interfaces/ILexChex.sol) | 0 | 0 | 0 | 0 | Interface |
| [ILexChexBadge](../src/interfaces/ILexChexBadge.sol) | 0 | 0 | 0 | 0 | Interface |
| [ILexScrowStorage](../src/interfaces/ILexScrowStorage.sol) | 0 | 0 | 0 | 0 | Interface |
| [IPaymentAgreementFinalizer](../src/interfaces/IPaymentAgreementFinalizer.sol) | 0 | 0 | 0 | 0 | Interface |
| [IRoundManager](../src/interfaces/IRoundManager.sol) | 0 | 0 | 0 | 0 | Interface |
| [IRoundManagerFactory](../src/interfaces/IRoundManagerFactory.sol) | 0 | 0 | 0 | 0 | Interface |
| [ISecondaryTradeStorage](../src/interfaces/ISecondaryTradeStorage.sol) | 0 | 0 | 0 | 0 | Interface |
| [ISignerConditions](../src/interfaces/ISignerConditions.sol) | 0 | 0 | 0 | 0 | Interface |
| [ITransferRestrictionHook](../src/interfaces/ITransferRestrictionHook.sol) | 0 | 0 | 0 | 0 | Interface |
| [IUriBuilder](../src/interfaces/IUriBuilder.sol) | 0 | 0 | 0 | 0 | Interface |
| [IZKPassportEligibilityCondition](../src/interfaces/IZKPassportEligibilityCondition.sol) | 0 | 0 | 0 | 0 | Interface |
| [IZKPassportVerifier](../src/interfaces/IZKPassportVerifier.sol) | 0 | 0 | 0 | 0 | Interface |
| [CertificateText](../src/libs/CertificateText.sol) | 0 | 0 | 0 | 1 | [periphery](catalog/periphery.md) |
| [CorpFactoryMetadataLib](../src/libs/CorpFactoryMetadataLib.sol) | 0 | 0 | 0 | 8 | [authority](catalog/authority.md), [rounds](catalog/rounds.md) |
| [EIP712Lib](../src/libs/EIP712Lib.sol) | 0 | 0 | 0 | 5 | [authority](catalog/authority.md) |
| [FactoryDeploymentLib](../src/libs/FactoryDeploymentLib.sol) | 0 | 0 | 0 | 3 | [authority](catalog/authority.md) |
| [JsonLib](../src/libs/JsonLib.sol) | 0 | 0 | 0 | 7 | [periphery](catalog/periphery.md) |
| [MetadataCall](../src/libs/MetadataCall.sol) | 0 | 0 | 0 | 3 | [periphery](catalog/periphery.md) |
| [ProportionalVaultMath](../src/libs/ProportionalVaultMath.sol) | 0 | 0 | 0 | 2 | [issuance](catalog/issuance.md) |
| [RoundLib](../src/libs/RoundLib.sol) | 0 | 0 | 0 | 3 | [rounds](catalog/rounds.md) |
| [SignerConditionLib](../src/libs/SignerConditionLib.sol) | 0 | 0 | 0 | 8 | [agreements](catalog/agreements.md) |
| [ZKPassportConditionLib](../src/libs/ZKPassportConditionLib.sol) | 0 | 0 | 0 | 5 | [agreements](catalog/agreements.md) |
| [auth](../src/libs/auth.sol) | 7 | 3 | 7 | 8 | [authority](catalog/authority.md) |
| [BaseSecondaryTradingCondition](../src/libs/conditions/BaseSecondaryTradingCondition.sol) | 0 | 1 | 0 | 0 | [conditions](catalog/conditions.md) |
| [IssuerApprovalRecertificationCondition](../src/libs/conditions/IssuerApprovalRecertificationCondition.sol) | 1 | 2 | 0 | 3 | [conditions](catalog/conditions.md) |
| [NonUSNationalityCondition](../src/libs/conditions/NonUSNationalityCondition.sol) | 6 | 1 | 9 | 1 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [OrCondition](../src/libs/conditions/OrCondition.sol) | 1 | 1 | 1 | 0 | [conditions](catalog/conditions.md) |
| [ZKPassportEligibilityCondition](../src/libs/conditions/ZKPassportEligibilityCondition.sol) | 5 | 6 | 17 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md), [credentials](catalog/credentials.md) |
| [ZKPassportEligibilityConditionFactory](../src/libs/conditions/ZKPassportEligibilityConditionFactory.sol) | 7 | 5 | 9 | 1 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [baseCondition](../src/libs/conditions/baseCondition.sol) | 0 | 1 | 0 | 0 | [conditions](catalog/conditions.md) |
| [lexchexCondition](../src/libs/conditions/lexchexCondition.sol) | 3 | 2 | 3 | 0 | [authority](catalog/authority.md), [conditions](catalog/conditions.md), [credentials](catalog/credentials.md) |
| [BadgeScopedCondition](../src/libs/conditions/secondary/BadgeScopedCondition.sol) | 2 | 3 | 0 | 3 | [conditions](catalog/conditions.md) |
| [CFIUSCondition](../src/libs/conditions/secondary/CFIUSCondition.sol) | 5 | 4 | 0 | 3 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [EligibilityCondition](../src/libs/conditions/secondary/EligibilityCondition.sol) | 3 | 2 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [GPLPApprovalCondition](../src/libs/conditions/secondary/GPLPApprovalCondition.sol) | 4 | 3 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [HolderCapCondition](../src/libs/conditions/secondary/HolderCapCondition.sol) | 8 | 5 | 0 | 6 | [authority](catalog/authority.md), [holders](catalog/holders.md) |
| [HoldingPeriodCondition](../src/libs/conditions/secondary/HoldingPeriodCondition.sol) | 3 | 2 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [KillSwitchCondition](../src/libs/conditions/secondary/KillSwitchCondition.sol) | 8 | 1 | 6 | 2 | [conditions](catalog/conditions.md) |
| [LegalOpinionCondition](../src/libs/conditions/secondary/LegalOpinionCondition.sol) | 6 | 5 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [LegionSoulboundCondition](../src/libs/conditions/secondary/LegionSoulboundCondition.sol) | 4 | 4 | 0 | 4 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [LexChexBadgeKindCondition](../src/libs/conditions/secondary/LexChexBadgeKindCondition.sol) | 4 | 4 | 0 | 5 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [RegSDistributionComplianceCondition](../src/libs/conditions/secondary/RegSDistributionComplianceCondition.sol) | 3 | 2 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [Rule144DisclosureCondition](../src/libs/conditions/secondary/Rule144DisclosureCondition.sol) | 4 | 4 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [SecondaryTradingConditionBase](../src/libs/conditions/secondary/SecondaryTradingConditionBase.sol) | 0 | 0 | 0 | 4 | [conditions](catalog/conditions.md) |
| [Section4a7DisclosureCondition](../src/libs/conditions/secondary/Section4a7DisclosureCondition.sol) | 5 | 5 | 0 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [TimeSettlementPeriodCondition](../src/libs/conditions/secondary/TimeSettlementPeriodCondition.sol) | 1 | 3 | 2 | 0 | [conditions](catalog/conditions.md) |
| [USStateOfResidenceCondition](../src/libs/conditions/secondary/USStateOfResidenceCondition.sol) | 4 | 4 | 1 | 2 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [LookThroughPolicy](../src/libs/policies/LookThroughPolicy.sol) | 0 | 0 | 0 | 2 | [certificates](catalog/certificates.md), [holders](catalog/holders.md) |
| [USJurisdictionPolicy](../src/libs/policies/USJurisdictionPolicy.sol) | 0 | 0 | 0 | 1 | [holders](catalog/holders.md) |
| [BorgAuthStorage](../src/storage/BorgAuthStorage.sol) | 0 | 0 | 0 | 3 | [authority](catalog/authority.md) |
| [CyberCorpSingleFactoryStorage](../src/storage/CyberCorpSingleFactoryStorage.sol) | 0 | 0 | 0 | 1 | [authority](catalog/authority.md) |
| [CyberScripStorage](../src/storage/CyberScripStorage.sol) | 0 | 0 | 0 | 1 | [issuance](catalog/issuance.md) |
| [CyberSharesStorage](../src/storage/CyberSharesStorage.sol) | 0 | 0 | 0 | 69 | [periphery](catalog/periphery.md) |
| [DealManagerFactoryStorage](../src/storage/DealManagerFactoryStorage.sol) | 0 | 0 | 1 | 11 | [authority](catalog/authority.md) |
| [DealManagerStorage](../src/storage/DealManagerStorage.sol) | 9 | 0 | 0 | 8 | [deals](catalog/deals.md) |
| [IssuanceManagerFactoryStorage](../src/storage/IssuanceManagerFactoryStorage.sol) | 0 | 0 | 0 | 1 | [authority](catalog/authority.md) |
| [IssuanceManagerStorage](../src/storage/IssuanceManagerStorage.sol) | 21 | 0 | 0 | 64 | [issuance](catalog/issuance.md) |
| [LedgerEntryTokenStorage](../src/storage/LedgerEntryTokenStorage.sol) | 29 | 2 | 0 | 53 | [certificates](catalog/certificates.md), [holders](catalog/holders.md), [periphery](catalog/periphery.md) |
| [LexScrowStorage](../src/storage/LexScrowStorage.sol) | 6 | 2 | 0 | 12 | [deals](catalog/deals.md), [rounds](catalog/rounds.md) |
| [RoundManagerFactoryStorage](../src/storage/RoundManagerFactoryStorage.sol) | 0 | 0 | 1 | 9 | [authority](catalog/authority.md) |
| [RoundManagerStorage](../src/storage/RoundManagerStorage.sol) | 12 | 1 | 0 | 33 | [rounds](catalog/rounds.md) |
| [SecondaryTradeStorage](../src/storage/SecondaryTradeStorage.sol) | 14 | 0 | 0 | 25 | [deals](catalog/deals.md) |
| [ACESAFEExtension](../src/storage/extensions/ACESAFEExtension.sol) | 2 | 4 | 1 | 1 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [ACESAFEExtensionV3](../src/storage/extensions/ACESAFEExtensionV3.sol) | 0 | 6 | 1 | 1 | [periphery](catalog/periphery.md) |
| [CyberCorpComplianceExtension](../src/storage/extensions/CyberCorpComplianceExtension.sol) | 2 | 4 | 1 | 5 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [CyberCorpExtension](../src/storage/extensions/CyberCorpExtension.sol) | 2 | 4 | 1 | 1 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [CyberCorpExtensionV2](../src/storage/extensions/CyberCorpExtensionV2.sol) | 2 | 4 | 1 | 1 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [CyberCorpFundExtension](../src/storage/extensions/CyberCorpFundExtension.sol) | 2 | 4 | 1 | 7 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [FundInterestExtensionV3](../src/storage/extensions/FundInterestExtensionV3.sol) | 2 | 12 | 1 | 6 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [ICertificateExtension](../src/storage/extensions/ICertificateExtension.sol) | 0 | 0 | 0 | 0 | Interface |
| [ICyberCorpExtension](../src/storage/extensions/ICyberCorpExtension.sol) | 0 | 0 | 0 | 0 | Interface |
| [SAFEExtension](../src/storage/extensions/SAFEExtension.sol) | 2 | 4 | 1 | 1 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [SAFEExtensionV3](../src/storage/extensions/SAFEExtensionV3.sol) | 0 | 6 | 1 | 1 | [periphery](catalog/periphery.md) |
| [SAFOExtension](../src/storage/extensions/SAFOExtension.sol) | 2 | 5 | 4 | 4 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [SAFTEExtension](../src/storage/extensions/SAFTEExtension.sol) | 2 | 4 | 2 | 5 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [SAFTEExtensionV2](../src/storage/extensions/SAFTEExtensionV2.sol) | 2 | 4 | 2 | 5 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [SAFTEExtensionV3](../src/storage/extensions/SAFTEExtensionV3.sol) | 0 | 6 | 1 | 1 | [periphery](catalog/periphery.md) |
| [SAFTExtension](../src/storage/extensions/SAFTExtension.sol) | 2 | 4 | 2 | 4 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [SAFTExtensionV2](../src/storage/extensions/SAFTExtensionV2.sol) | 2 | 4 | 2 | 4 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [SAFTExtensionV3](../src/storage/extensions/SAFTExtensionV3.sol) | 0 | 6 | 1 | 2 | [periphery](catalog/periphery.md) |
| [ScopedDataLayerLib](../src/storage/extensions/ScopedDataLayerLib.sol) | 0 | 0 | 0 | 1 | [periphery](catalog/periphery.md) |
| [ShareCertDataLayerLib](../src/storage/extensions/ShareCertDataLayerLib.sol) | 0 | 5 | 0 | 7 | [periphery](catalog/periphery.md) |
| [ShareExtension](../src/storage/extensions/ShareExtension.sol) | 2 | 6 | 4 | 24 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [ShareExtensionLogic](../src/storage/extensions/ShareExtensionLogic.sol) | 0 | 19 | 2 | 10 | [periphery](catalog/periphery.md) |
| [ShareExtensionV3](../src/storage/extensions/ShareExtensionV3.sol) | 0 | 8 | 1 | 0 | [periphery](catalog/periphery.md) |
| [TokenWarrantExtension](../src/storage/extensions/TokenWarrantExtension.sol) | 2 | 4 | 2 | 6 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [TokenWarrantExtensionV2](../src/storage/extensions/TokenWarrantExtensionV2.sol) | 2 | 4 | 2 | 6 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [TokenWarrantExtensionV3](../src/storage/extensions/TokenWarrantExtensionV3.sol) | 0 | 6 | 1 | 1 | [periphery](catalog/periphery.md) |

## Other internal helpers

The compiler reference walk follows declaration IDs inside the project. It does not resolve runtime dispatch, inline assembly or external callers. Absence of a path does not prove dead code.

### CertificateImageBuilder

Alternate credential renderer and formatting helpers.

[buildLexChexSVG](../src/CertificateImageBuilder.sol#L51), [_generateMetaLeXLogo](../src/CertificateImageBuilder.sol#L186), [_generateSVGBody](../src/CertificateImageBuilder.sol#L196), [_generateDefs](../src/CertificateImageBuilder.sol#L221), [_timestampToDate](../src/CertificateImageBuilder.sol#L244), [_civilFromDays](../src/CertificateImageBuilder.sol#L250), [_uintToString](../src/CertificateImageBuilder.sol#L266), [_bytes32ToHexString](../src/CertificateImageBuilder.sol#L284)

### IssuanceManager

Unused factory-or-owner modifier. It grants no access on its own.

[onlyUpgradeFactory](../src/IssuanceManager.sol#L135)

### lexchexStorage

Legacy certificate URI field accessors.

[getCertificateUri](../src/creds/storage/lexchexStorage.sol#L69), [setCertificateUri](../src/creds/storage/lexchexStorage.sol#L85)

### CyberSharesStorage

Separate legacy balances, ownership, enumeration and metadata helpers. No claim that a public entry point runs them.

[getSecurityType](../src/storage/CyberSharesStorage.sol#L135), [getSecuritySeries](../src/storage/CyberSharesStorage.sol#L139), [getDefaultLegend](../src/storage/CyberSharesStorage.sol#L147), [getTotalSupply](../src/storage/CyberSharesStorage.sol#L168), [getBalance](../src/storage/CyberSharesStorage.sol#L172), [setTotalSupply](../src/storage/CyberSharesStorage.sol#L214), [setBalance](../src/storage/CyberSharesStorage.sol#L218), [addBalance](../src/storage/CyberSharesStorage.sol#L222), [subtractBalance](../src/storage/CyberSharesStorage.sol#L227), [isVoidedCertificate](../src/storage/CyberSharesStorage.sol#L232), [exists](../src/storage/CyberSharesStorage.sol#L240), [setTokenOwner](../src/storage/CyberSharesStorage.sol#L249), [getNftBalance](../src/storage/CyberSharesStorage.sol#L253), [setNftBalance](../src/storage/CyberSharesStorage.sol#L257), [getTokenApproval](../src/storage/CyberSharesStorage.sol#L261), [getOwnedTokens](../src/storage/CyberSharesStorage.sol#L281), [getOwnedTokenIndex](../src/storage/CyberSharesStorage.sol#L290), [setOwnedTokenIndex](../src/storage/CyberSharesStorage.sol#L294), [getAllTokens](../src/storage/CyberSharesStorage.sol#L298), [getTokenIndex](../src/storage/CyberSharesStorage.sol#L302), [setTokenIndex](../src/storage/CyberSharesStorage.sol#L306), [setSharesCertificateDetails](../src/storage/CyberSharesStorage.sol#L314), [getSharesEndorsements](../src/storage/CyberSharesStorage.sol#L318), [setSharesEndorsements](../src/storage/CyberSharesStorage.sol#L322), [getOwners](../src/storage/CyberSharesStorage.sol#L326), [setOwners](../src/storage/CyberSharesStorage.sol#L330), [getCertLegend](../src/storage/CyberSharesStorage.sol#L334), [setCertLegend](../src/storage/CyberSharesStorage.sol#L338), [getRestrictionHookById](../src/storage/CyberSharesStorage.sol#L342), [setRestrictionHookById](../src/storage/CyberSharesStorage.sol#L346), [getExtension](../src/storage/CyberSharesStorage.sol#L350), [setExtension](../src/storage/CyberSharesStorage.sol#L354), [getCertificateUri](../src/storage/CyberSharesStorage.sol#L358), [setCertificateUri](../src/storage/CyberSharesStorage.sol#L362), [isEndorsementRequired](../src/storage/CyberSharesStorage.sol#L366), [setEndorsementRequired](../src/storage/CyberSharesStorage.sol#L370), [getVoided](../src/storage/CyberSharesStorage.sol#L374), [setVoided](../src/storage/CyberSharesStorage.sol#L377), [getSecurityStatus](../src/storage/CyberSharesStorage.sol#L381), [setSecurityStatus](../src/storage/CyberSharesStorage.sol#L384), [incrementBalance](../src/storage/CyberSharesStorage.sol#L394), [addTokenToOwnerEnumeration](../src/storage/CyberSharesStorage.sol#L397), [addTokenToAllTokensEnumeration](../src/storage/CyberSharesStorage.sol#L402)

### IssuanceManagerStorage

Internal printer removal. No removal transition in the class model.

[removePrinter](../src/storage/IssuanceManagerStorage.sol#L321)

### LedgerEntryTokenStorage

Raw getters and setters for lot, hook, legend and extension data.

[getStoredCertificateDetails](../src/storage/LedgerEntryTokenStorage.sol#L1068), [getEndorsements](../src/storage/LedgerEntryTokenStorage.sol#L1098), [getOwnerDetails](../src/storage/LedgerEntryTokenStorage.sol#L1102), [setCertificateDetails](../src/storage/LedgerEntryTokenStorage.sol#L1111), [addEndorsement](../src/storage/LedgerEntryTokenStorage.sol#L1115), [setCertificateUri](../src/storage/LedgerEntryTokenStorage.sol#L1133), [isTokenTransferable](../src/storage/LedgerEntryTokenStorage.sol#L1141), [setRestrictionHook](../src/storage/LedgerEntryTokenStorage.sol#L1157), [setGlobalRestrictionHook](../src/storage/LedgerEntryTokenStorage.sol#L1161), [getDefaultLegend](../src/storage/LedgerEntryTokenStorage.sol#L1166), [setDefaultLegend](../src/storage/LedgerEntryTokenStorage.sol#L1170), [getExtension](../src/storage/LedgerEntryTokenStorage.sol#L1181)

### RoundManagerFactoryStorage

Internal base fee getter. The effective caller rate has its own rule.

[getDefaultFeeRatio](../src/storage/RoundManagerFactoryStorage.sol#L85)

### SecondaryTradeStorage

Internal test for a nonzero escrow counterparty.

[hasSecondaryEscrow](../src/storage/SecondaryTradeStorage.sol#L148)
