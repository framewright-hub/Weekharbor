// swift-tools-version: 5.10
import PackageDescription
let package = Package(name:"Weekharbor", platforms:[.macOS(.v14)],targets:[
    .executableTarget(name:"Weekharbor"),
    .testTarget(name:"WeekharborTests",dependencies:["Weekharbor"])
])
