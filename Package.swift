// swift-tools-version: 5.10
import PackageDescription
let package = Package(name:"RayLogic",targets:[.target(name:"RayLogic",path:"Core"),.testTarget(name:"LogicTests",dependencies:["RayLogic"],path:"Tests")])
