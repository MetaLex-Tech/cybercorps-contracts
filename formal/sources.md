# Source coverage

Base revision [10db2c1f42](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/10db2c1f42933198c5b9d9fdd89fd58b1001a649/src).
The SHA-256 digest of the sorted compiler inputs is `ea980d5d1ca945dccf46542d65c183e86ed9df69fee0087f6a9d92127b70e880`.

The count includes constructors, overloads and public library functions declared here. It excludes inherited functions from dependencies. A chapter reference identifies a rule to review, without asserting that the entire function or file is verified.

| Solidity source | Write declarations | Catalogue chapters or scope |
|---|---:|---|
| [CertificateImageBuilder](../src/CertificateImageBuilder.sol) | 0 | [periphery](catalog/periphery.md) |
| [CertificateImageBuilderContract](../src/CertificateImageBuilderContract.sol) | 0 | [periphery](catalog/periphery.md) |
| [CertificateImageContentBuilder](../src/CertificateImageContentBuilder.sol) | 0 | [periphery](catalog/periphery.md) |
| [CertificateUriBuilder](../src/CertificateUriBuilder.sol) | 3 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [CyberAgreementRegistry](../src/CyberAgreementRegistry.sol) | 23 | [agreements](catalog/agreements.md), [authority](catalog/authority.md) |
| [CyberCorp](../src/CyberCorp.sol) | 16 | [authority](catalog/authority.md) |
| [CyberCorpConstants](../src/CyberCorpConstants.sol) | 0 | Data definitions |
| [CyberCorpFactory](../src/CyberCorpFactory.sol) | 13 | [authority](catalog/authority.md) |
| [CyberCorpSingleFactory](../src/CyberCorpSingleFactory.sol) | 4 | [authority](catalog/authority.md) |
| [CyberScrip](../src/CyberScrip.sol) | 12 | [authority](catalog/authority.md), [issuance](catalog/issuance.md) |
| [CyberShares](../src/CyberShares.sol) | 16 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [DealManager](../src/DealManager.sol) | 35 | [authority](catalog/authority.md), [deals](catalog/deals.md) |
| [DealManagerFactory](../src/DealManagerFactory.sol) | 10 | [authority](catalog/authority.md) |
| [DealManagerWithMigration](../src/DealManagerWithMigration.sol) | 1 | [authority](catalog/authority.md) |
| [HolderLimitTracker](../src/HolderLimitTracker.sol) | 11 | [authority](catalog/authority.md), [holders](catalog/holders.md) |
| [IssuanceManager](../src/IssuanceManager.sol) | 27 | [authority](catalog/authority.md), [issuance](catalog/issuance.md) |
| [IssuanceManagerFactory](../src/IssuanceManagerFactory.sol) | 6 | [authority](catalog/authority.md) |
| [IssuanceManagerWithMigration](../src/IssuanceManagerWithMigration.sol) | 0 | Commented out |
| [LedgerEntryToken](../src/LedgerEntryToken.sol) | 44 | [authority](catalog/authority.md), [certificates](catalog/certificates.md), [periphery](catalog/periphery.md) |
| [MetaDAOFactory](../src/MetaDAOFactory.sol) | 19 | [authority](catalog/authority.md) |
| [ParentCoFactory](../src/ParentCoFactory.sol) | 15 | [authority](catalog/authority.md) |
| [PaymentAgreementFinalizer](../src/PaymentAgreementFinalizer.sol) | 18 | [agreements](catalog/agreements.md) |
| [PumpCorpFactory](../src/PumpCorpFactory.sol) | 13 | [authority](catalog/authority.md) |
| [RoundManager](../src/RoundManager.sol) | 23 | [authority](catalog/authority.md), [rounds](catalog/rounds.md) |
| [RoundManagerFactory](../src/RoundManagerFactory.sol) | 8 | [authority](catalog/authority.md), [rounds](catalog/rounds.md) |
| [SafeCertificateConverter](../src/converters/SafeCertificateConverter.sol) | 0 | [periphery](catalog/periphery.md) |
| [LeXcheXBadgeRender](../src/creds/LeXcheXBadgeRender.sol) | 0 | [periphery](catalog/periphery.md) |
| [lexchex](../src/creds/lexchex.sol) | 6 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [lexchexBadge](../src/creds/lexchexBadge.sol) | 9 | [authority](catalog/authority.md), [credentials](catalog/credentials.md), [periphery](catalog/periphery.md) |
| [lexchexMinter](../src/creds/lexchexMinter.sol) | 10 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [lexchexBadgeStorage](../src/creds/storage/lexchexBadgeStorage.sol) | 0 | [credentials](catalog/credentials.md) |
| [lexchexStorage](../src/creds/storage/lexchexStorage.sol) | 0 | [credentials](catalog/credentials.md) |
| [RoundManagerUpgradeHelper](../src/helpers/RoundManagerUpgradeHelper.sol) | 2 | [authority](catalog/authority.md) |
| [BaseTransferHook](../src/hooks/transfer/BaseTransferHook.sol) | 1 | [periphery](catalog/periphery.md) |
| [WhitelistTransferHook](../src/hooks/transfer/WhitelistTransferHook.sol) | 3 | [authority](catalog/authority.md), [periphery](catalog/periphery.md) |
| [MetalexIssuerFeeHook](../src/hooks/uniswap/MetalexIssuerFeeHook.sol) | 7 | [periphery](catalog/periphery.md) |
| [FeeTypes](../src/interfaces/FeeTypes.sol) | 0 | Data definitions |
| [IAuthAdapter](../src/interfaces/IAuthAdapter.sol) | 0 | Interface |
| [ICertificateConverter](../src/interfaces/ICertificateConverter.sol) | 0 | Interface |
| [ICertificateImageBuilder](../src/interfaces/ICertificateImageBuilder.sol) | 0 | Interface |
| [ICondition](../src/interfaces/ICondition.sol) | 0 | Interface |
| [ICredentialQueryHook](../src/interfaces/ICredentialQueryHook.sol) | 0 | Interface |
| [ICyberAgreementRegistry](../src/interfaces/ICyberAgreementRegistry.sol) | 0 | Interface |
| [ICyberCorp](../src/interfaces/ICyberCorp.sol) | 0 | Interface |
| [ICyberCorpSingleFactory](../src/interfaces/ICyberCorpSingleFactory.sol) | 0 | Interface |
| [ICyberScrip](../src/interfaces/ICyberScrip.sol) | 0 | Interface |
| [IDealManager](../src/interfaces/IDealManager.sol) | 0 | Interface |
| [IDealManagerFactory](../src/interfaces/IDealManagerFactory.sol) | 0 | Interface |
| [IDealManagerStorage](../src/interfaces/IDealManagerStorage.sol) | 0 | Interface |
| [IERC5484](../src/interfaces/IERC5484.sol) | 0 | Interface |
| [IHolderLimitTracker](../src/interfaces/IHolderLimitTracker.sol) | 0 | Interface |
| [IIssuanceManager](../src/interfaces/IIssuanceManager.sol) | 0 | Interface |
| [IIssuanceManagerFactory](../src/interfaces/IIssuanceManagerFactory.sol) | 0 | Interface |
| [ILedgerEntryToken](../src/interfaces/ILedgerEntryToken.sol) | 0 | Interface |
| [ILexChex](../src/interfaces/ILexChex.sol) | 0 | Interface |
| [ILexChexBadge](../src/interfaces/ILexChexBadge.sol) | 0 | Interface |
| [ILexScrowStorage](../src/interfaces/ILexScrowStorage.sol) | 0 | Interface |
| [IPaymentAgreementFinalizer](../src/interfaces/IPaymentAgreementFinalizer.sol) | 0 | Interface |
| [IRoundManager](../src/interfaces/IRoundManager.sol) | 0 | Interface |
| [IRoundManagerFactory](../src/interfaces/IRoundManagerFactory.sol) | 0 | Interface |
| [ISecondaryTradeStorage](../src/interfaces/ISecondaryTradeStorage.sol) | 0 | Interface |
| [ISignerConditions](../src/interfaces/ISignerConditions.sol) | 0 | Interface |
| [ITransferRestrictionHook](../src/interfaces/ITransferRestrictionHook.sol) | 0 | Interface |
| [IUriBuilder](../src/interfaces/IUriBuilder.sol) | 0 | Interface |
| [IZKPassportEligibilityCondition](../src/interfaces/IZKPassportEligibilityCondition.sol) | 0 | Interface |
| [IZKPassportVerifier](../src/interfaces/IZKPassportVerifier.sol) | 0 | Interface |
| [CertificateText](../src/libs/CertificateText.sol) | 0 | [periphery](catalog/periphery.md) |
| [CorpFactoryMetadataLib](../src/libs/CorpFactoryMetadataLib.sol) | 0 | [authority](catalog/authority.md), [rounds](catalog/rounds.md) |
| [EIP712Lib](../src/libs/EIP712Lib.sol) | 0 | [authority](catalog/authority.md) |
| [FactoryDeploymentLib](../src/libs/FactoryDeploymentLib.sol) | 0 | [authority](catalog/authority.md) |
| [JsonLib](../src/libs/JsonLib.sol) | 0 | [periphery](catalog/periphery.md) |
| [MetadataCall](../src/libs/MetadataCall.sol) | 0 | [periphery](catalog/periphery.md) |
| [ProportionalVaultMath](../src/libs/ProportionalVaultMath.sol) | 0 | [issuance](catalog/issuance.md) |
| [RoundLib](../src/libs/RoundLib.sol) | 0 | [rounds](catalog/rounds.md) |
| [SignerConditionLib](../src/libs/SignerConditionLib.sol) | 0 | [agreements](catalog/agreements.md) |
| [ZKPassportConditionLib](../src/libs/ZKPassportConditionLib.sol) | 0 | [agreements](catalog/agreements.md) |
| [auth](../src/libs/auth.sol) | 7 | [authority](catalog/authority.md) |
| [BaseSecondaryTradingCondition](../src/libs/conditions/BaseSecondaryTradingCondition.sol) | 0 | [conditions](catalog/conditions.md) |
| [IssuerApprovalRecertificationCondition](../src/libs/conditions/IssuerApprovalRecertificationCondition.sol) | 1 | [conditions](catalog/conditions.md) |
| [NonUSNationalityCondition](../src/libs/conditions/NonUSNationalityCondition.sol) | 6 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [OrCondition](../src/libs/conditions/OrCondition.sol) | 1 | [conditions](catalog/conditions.md) |
| [ZKPassportEligibilityCondition](../src/libs/conditions/ZKPassportEligibilityCondition.sol) | 5 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [ZKPassportEligibilityConditionFactory](../src/libs/conditions/ZKPassportEligibilityConditionFactory.sol) | 7 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [baseCondition](../src/libs/conditions/baseCondition.sol) | 0 | [conditions](catalog/conditions.md) |
| [lexchexCondition](../src/libs/conditions/lexchexCondition.sol) | 3 | [authority](catalog/authority.md), [credentials](catalog/credentials.md) |
| [BadgeScopedCondition](../src/libs/conditions/secondary/BadgeScopedCondition.sol) | 2 | [conditions](catalog/conditions.md) |
| [CFIUSCondition](../src/libs/conditions/secondary/CFIUSCondition.sol) | 5 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [EligibilityCondition](../src/libs/conditions/secondary/EligibilityCondition.sol) | 3 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [GPLPApprovalCondition](../src/libs/conditions/secondary/GPLPApprovalCondition.sol) | 4 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [HolderCapCondition](../src/libs/conditions/secondary/HolderCapCondition.sol) | 8 | [authority](catalog/authority.md), [holders](catalog/holders.md) |
| [HoldingPeriodCondition](../src/libs/conditions/secondary/HoldingPeriodCondition.sol) | 3 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [KillSwitchCondition](../src/libs/conditions/secondary/KillSwitchCondition.sol) | 8 | [conditions](catalog/conditions.md) |
| [LegalOpinionCondition](../src/libs/conditions/secondary/LegalOpinionCondition.sol) | 6 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [LegionSoulboundCondition](../src/libs/conditions/secondary/LegionSoulboundCondition.sol) | 4 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [LexChexBadgeKindCondition](../src/libs/conditions/secondary/LexChexBadgeKindCondition.sol) | 4 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [RegSDistributionComplianceCondition](../src/libs/conditions/secondary/RegSDistributionComplianceCondition.sol) | 3 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [Rule144DisclosureCondition](../src/libs/conditions/secondary/Rule144DisclosureCondition.sol) | 4 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [SecondaryTradingConditionBase](../src/libs/conditions/secondary/SecondaryTradingConditionBase.sol) | 0 | [conditions](catalog/conditions.md) |
| [Section4a7DisclosureCondition](../src/libs/conditions/secondary/Section4a7DisclosureCondition.sol) | 5 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [TimeSettlementPeriodCondition](../src/libs/conditions/secondary/TimeSettlementPeriodCondition.sol) | 1 | [conditions](catalog/conditions.md) |
| [USStateOfResidenceCondition](../src/libs/conditions/secondary/USStateOfResidenceCondition.sol) | 4 | [authority](catalog/authority.md), [conditions](catalog/conditions.md) |
| [LookThroughPolicy](../src/libs/policies/LookThroughPolicy.sol) | 0 | [holders](catalog/holders.md) |
| [USJurisdictionPolicy](../src/libs/policies/USJurisdictionPolicy.sol) | 0 | [holders](catalog/holders.md) |
| [BorgAuthStorage](../src/storage/BorgAuthStorage.sol) | 0 | [authority](catalog/authority.md) |
| [CyberCorpSingleFactoryStorage](../src/storage/CyberCorpSingleFactoryStorage.sol) | 0 | [authority](catalog/authority.md) |
| [CyberScripStorage](../src/storage/CyberScripStorage.sol) | 0 | [issuance](catalog/issuance.md) |
| [CyberSharesStorage](../src/storage/CyberSharesStorage.sol) | 0 | [periphery](catalog/periphery.md) |
| [DealManagerFactoryStorage](../src/storage/DealManagerFactoryStorage.sol) | 0 | [authority](catalog/authority.md) |
| [DealManagerStorage](../src/storage/DealManagerStorage.sol) | 9 | [deals](catalog/deals.md) |
| [IssuanceManagerFactoryStorage](../src/storage/IssuanceManagerFactoryStorage.sol) | 0 | [authority](catalog/authority.md) |
| [IssuanceManagerStorage](../src/storage/IssuanceManagerStorage.sol) | 21 | [issuance](catalog/issuance.md) |
| [LedgerEntryTokenStorage](../src/storage/LedgerEntryTokenStorage.sol) | 29 | [certificates](catalog/certificates.md), [periphery](catalog/periphery.md) |
| [LexScrowStorage](../src/storage/LexScrowStorage.sol) | 6 | [deals](catalog/deals.md), [rounds](catalog/rounds.md) |
| [RoundManagerFactoryStorage](../src/storage/RoundManagerFactoryStorage.sol) | 0 | [authority](catalog/authority.md) |
| [RoundManagerStorage](../src/storage/RoundManagerStorage.sol) | 12 | [rounds](catalog/rounds.md) |
| [SecondaryTradeStorage](../src/storage/SecondaryTradeStorage.sol) | 14 | [deals](catalog/deals.md) |
| [ACESAFEExtension](../src/storage/extensions/ACESAFEExtension.sol) | 2 | [authority](catalog/authority.md) |
| [ACESAFEExtensionV3](../src/storage/extensions/ACESAFEExtensionV3.sol) | 0 | [periphery](catalog/periphery.md) |
| [CyberCorpComplianceExtension](../src/storage/extensions/CyberCorpComplianceExtension.sol) | 2 | [authority](catalog/authority.md) |
| [CyberCorpExtension](../src/storage/extensions/CyberCorpExtension.sol) | 2 | [authority](catalog/authority.md) |
| [CyberCorpExtensionV2](../src/storage/extensions/CyberCorpExtensionV2.sol) | 2 | [authority](catalog/authority.md) |
| [CyberCorpFundExtension](../src/storage/extensions/CyberCorpFundExtension.sol) | 2 | [authority](catalog/authority.md) |
| [FundInterestExtensionV3](../src/storage/extensions/FundInterestExtensionV3.sol) | 2 | [authority](catalog/authority.md) |
| [ICertificateExtension](../src/storage/extensions/ICertificateExtension.sol) | 0 | Interface |
| [ICyberCorpExtension](../src/storage/extensions/ICyberCorpExtension.sol) | 0 | Interface |
| [SAFEExtension](../src/storage/extensions/SAFEExtension.sol) | 2 | [authority](catalog/authority.md) |
| [SAFEExtensionV3](../src/storage/extensions/SAFEExtensionV3.sol) | 0 | [periphery](catalog/periphery.md) |
| [SAFOExtension](../src/storage/extensions/SAFOExtension.sol) | 2 | [authority](catalog/authority.md) |
| [SAFTEExtension](../src/storage/extensions/SAFTEExtension.sol) | 2 | [authority](catalog/authority.md) |
| [SAFTEExtensionV2](../src/storage/extensions/SAFTEExtensionV2.sol) | 2 | [authority](catalog/authority.md) |
| [SAFTEExtensionV3](../src/storage/extensions/SAFTEExtensionV3.sol) | 0 | [periphery](catalog/periphery.md) |
| [SAFTExtension](../src/storage/extensions/SAFTExtension.sol) | 2 | [authority](catalog/authority.md) |
| [SAFTExtensionV2](../src/storage/extensions/SAFTExtensionV2.sol) | 2 | [authority](catalog/authority.md) |
| [SAFTExtensionV3](../src/storage/extensions/SAFTExtensionV3.sol) | 0 | [periphery](catalog/periphery.md) |
| [ScopedDataLayerLib](../src/storage/extensions/ScopedDataLayerLib.sol) | 0 | [periphery](catalog/periphery.md) |
| [ShareCertDataLayerLib](../src/storage/extensions/ShareCertDataLayerLib.sol) | 0 | [periphery](catalog/periphery.md) |
| [ShareExtension](../src/storage/extensions/ShareExtension.sol) | 2 | [authority](catalog/authority.md) |
| [ShareExtensionLogic](../src/storage/extensions/ShareExtensionLogic.sol) | 0 | [periphery](catalog/periphery.md) |
| [ShareExtensionV3](../src/storage/extensions/ShareExtensionV3.sol) | 0 | [periphery](catalog/periphery.md) |
| [TokenWarrantExtension](../src/storage/extensions/TokenWarrantExtension.sol) | 2 | [authority](catalog/authority.md) |
| [TokenWarrantExtensionV2](../src/storage/extensions/TokenWarrantExtensionV2.sol) | 2 | [authority](catalog/authority.md) |
| [TokenWarrantExtensionV3](../src/storage/extensions/TokenWarrantExtensionV3.sol) | 0 | [periphery](catalog/periphery.md) |
