# PXLABS bus integration harness (Codex R5 items 2/3): the REAL PXLABSCommandBus,
# PXLABSApi, PXLABSStream and PXLABSMappingRecorder.qml, with a fake pxlabs CLI.
cmake_minimum_required(VERSION 3.21)
project(pxlabs_bus_harness LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_AUTOMOC ON)
find_package(Qt6 REQUIRED COMPONENTS Core Gui Qml Quick)
set(SRC ${CMAKE_CURRENT_SOURCE_DIR}/../../../src/Utilities)
add_executable(pxlabs_bus_harness
    main.cpp
    stubs/MultiVehicleManager.h stubs/QmlObjectListModel.h stubs/Vehicle.h stubs/VehicleLinkManager.h
    ${SRC}/PXLABSCommandBus.h ${SRC}/PXLABSCommandBus.cc
    ${SRC}/PXLABSApi.h ${SRC}/PXLABSApi.cc
    ${SRC}/PXLABSStream.h ${SRC}/PXLABSStream.cc)
target_include_directories(pxlabs_bus_harness PRIVATE stubs ${SRC})
target_link_libraries(pxlabs_bus_harness PRIVATE Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick)
