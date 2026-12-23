#pragma once
#include "QmlObjectListModel.h"
// No vehicle in the harness: mapping/camera actions are Allow; everything else Deny.
class MultiVehicleManager { public: static MultiVehicleManager* instance() { return nullptr; } QmlObjectListModel* vehicles() { return nullptr; } };
