#pragma once
#include <QObject>
#include "VehicleLinkManager.h"
class Vehicle : public QObject {
    Q_OBJECT
public:
    bool armed() const { return false; }
    VehicleLinkManager* vehicleLinkManager() { return nullptr; }
};
