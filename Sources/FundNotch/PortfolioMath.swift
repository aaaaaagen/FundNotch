import Foundation

enum PortfolioMath {
    static func totalAssets(
        accountAsset: Double?,
        importedAssets: Double,
        todayProfit: Double,
        snapshotIncludesTodayProfit: Bool
    ) -> Double {
        (accountAsset ?? importedAssets) + (snapshotIncludesTodayProfit ? 0 : todayProfit)
    }
}
