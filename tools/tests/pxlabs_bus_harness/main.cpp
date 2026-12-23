// PXLABS bus integration harness. Usage: pxlabs_bus_harness <rundir> <driver.qml> <python.exe> <fake_cli.py>
#include <QDateTime>
#include <QFile>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QSettings>
#include <QTimer>
#include "PXLABSApi.h"

class Harness : public QObject {
    Q_OBJECT
public:
    explicit Harness(QString dir) : _dir(std::move(dir)) {}
    Q_INVOKABLE void log(const QString& msg) {
        QFile f(_dir + "/events.log");
        if (f.open(QIODevice::Append | QIODevice::Text))
            f.write(QString("%1 HARNESS %2\n").arg(QDateTime::currentMSecsSinceEpoch()).arg(msg).toUtf8());
    }
    Q_INVOKABLE void setScenario(const QString& json) {
        QFile f(_dir + "/scenario.json.tmp");
        if (f.open(QIODevice::WriteOnly | QIODevice::Truncate)) { f.write(json.toUtf8()); f.close(); }
        QFile::remove(_dir + "/scenario.json");
        QFile::rename(_dir + "/scenario.json.tmp", _dir + "/scenario.json");
    }
    Q_INVOKABLE void quit(int code) { QTimer::singleShot(200, [code]() { QCoreApplication::exit(code); }); }
private:
    QString _dir;
};

int main(int argc, char** argv)
{
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    if (argc < 5) return 2;
    const QString dir = QString::fromLocal8Bit(argv[1]);
    qputenv("PXF_DIR", dir.toLocal8Bit());
    QCoreApplication::setOrganizationName("PXLABS-Harness");
    QCoreApplication::setApplicationName("BusHarness");
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, dir);
    {
        QSettings s;   // the bus reads these keys at each launch
        s.setValue("PXLABS/cliPath", QString::fromLocal8Bit(argv[4]));
        s.setValue("PXLABS/pythonPath", QString::fromLocal8Bit(argv[3]));
    }
    // Same registrations as QGCApplication.cc
    qmlRegisterSingletonType<PXLABSApi>("QGroundControl.PXLABS", 1, 0, "Pxlabs", [](QQmlEngine*, QJSEngine*) { return new PXLABSApi(); });
    qmlRegisterUncreatableType<PXLABSRequest>("QGroundControl.PXLABS", 1, 0, "PXLABSRequest", "api");
    qmlRegisterUncreatableType<PXLABSNode>("QGroundControl.PXLABS", 1, 0, "PXLABSNode", "api");
    qmlRegisterUncreatableType<PXLABSCompanionNode>("QGroundControl.PXLABS", 1, 0, "PXLABSCompanionNode", "api");
    qmlRegisterUncreatableType<PXLABSRelayNode>("QGroundControl.PXLABS", 1, 0, "PXLABSRelayNode", "api");
    qmlRegisterUncreatableType<PXLABSStream>("QGroundControl.PXLABS", 1, 0, "PXLABSStream", "api");

    Harness h(dir);
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty("H", &h);
    engine.load(QUrl::fromLocalFile(QString::fromLocal8Bit(argv[2])));
    if (engine.rootObjects().isEmpty()) return 3;
    QTimer::singleShot(10 * 60 * 1000, []() { QCoreApplication::exit(9); });   // hard cap
    return app.exec();
}
#include "main.moc"
