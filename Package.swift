// swift-tools-version: 5.10
import PackageDescription
let package = Package(name:"RayLogic",platforms:[.macOS(.v13)],targets:[.target(name:"RayLogic",path:"Core"),.testTarget(name:"LogicTests",dependencies:["RayLogic"],path:"Tests")])
