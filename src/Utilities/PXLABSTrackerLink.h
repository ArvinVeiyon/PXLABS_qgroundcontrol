// PXLABS integration — additive file, do not modify existing QGC code
//
// PXLABSTrackerLink — antenna tracker status for the toolbar chip (READ ONLY).
//
// Polls the tracker bridge's text control socket (127.0.0.1:7411, one line per
// request) with `status` once per second. No other command is ever sent from
// here, so G-Control cannot move the antenna: control stays in Tracker Station,
// which launchStation() opens. Registered in QML as the singleton `PxlabsTracker`.

#pragma once

#include <QByteArray>
#include <QElapsedTimer>
#include <QObject>
#include <QString>
#include <QTcpSocket>
#include <QTimer>

class PXLABSTrackerLink : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool    live      READ live      NOTIFY statusChanged)   // bridge answered in the last 5 s
    Q_PROPERTY(QString state     READ state     NOTIFY statusChanged)   // bridge state, "" when not live
    Q_PROPERTY(double  bearing   READ bearing   NOTIFY statusChanged)   // true bearing of the antenna, NaN unknown
    Q_PROPERTY(double  elevation READ elevation NOTIFY statusChanged)   // NaN unknown
    Q_PROPERTY(double  distance  READ distance  NOTIFY statusChanged)   // m to the vehicle, NaN without a fresh fix

public:
    explicit PXLABSTrackerLink(QObject* parent = nullptr);
    ~PXLABSTrackerLink() override;

    bool    live()      const { return _live; }
    QString state()     const { return _live ? _state : QString(); }
    double  bearing()   const { return _bearing; }
    double  elevation() const { return _elevation; }
    double  distance()  const { return _distance; }

    // Opens Tracker Station (or brings its window to the front if it is open).
    // It is independent of G-Control and stays open when G-Control closes.
    // Search order: the app the operator selected, <G-Control>/tools/tracker-station,
    // then the normal Tracker Station installation.
    // Returns "" on success, else a message for the operator.
    Q_INVOKABLE QString launchStation();

    // Remember the app the operator selected (.exe, .bat or app.py). Returns "" or a message.
    Q_INVOKABLE QString setStationApp(const QString& file);

signals:
    void statusChanged();

private:
    void _poll();
    void _onReadyRead();
    void _setOffline();
    void _handle(const QByteArray& line);
    bool _showOpenStation() const;
    QString _findStation() const;

    QTcpSocket _sock;
    QTimer     _pollTimer;
    QTimer     _staleTimer;
    QByteArray _buf;
    QString    _host;
    quint16    _port = 7411;
    QElapsedTimer _launched;
    bool       _live = false;
    bool       _waiting = false;      // one request in flight at a time
    int        _skip = 0;             // reconnect back-off, in poll ticks
    QString    _state;
    double     _bearing = qQNaN();
    double     _elevation = qQNaN();
    double     _distance = qQNaN();
};
