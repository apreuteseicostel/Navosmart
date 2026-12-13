#pragma once
#include "NavoKoggerDatasetAdapter.h"
#include "../kogger_native/NavoKoggerService.h"
#include <QObject>
#include <QPointer>
#include <QMetaObject>
#include <cmath>
#include "../kogger_native/navo_surface_mesh.h"
#include "../kogger_native/navo_native_isobaths.h"

// Live input bridge. Upstream Dataset processing is enabled only after the
// complete KoggerApp dependency tree passes the Android build.
class NavoKoggerChartBridge : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap nativeSurfaceMesh READ nativeSurfaceMesh NOTIFY nativeSurfaceChanged)
    Q_PROPERTY(QVariantMap nativeIsobaths READ nativeIsobaths NOTIFY nativeIsobathsChanged)
    Q_PROPERTY(bool isobathsEnabled READ isobathsEnabled WRITE setIsobathsEnabled NOTIFY isobathsSettingsChanged)
    Q_PROPERTY(double isobathsStepMeters READ isobathsStepMeters WRITE setIsobathsStepMeters NOTIFY isobathsSettingsChanged)
    Q_PROPERTY(bool channelReady READ channelReady NOTIFY recordsChanged)
    Q_PROPERTY(double bottomDepthM READ bottomDepthM NOTIFY recordsChanged)
    Q_PROPERTY(int processedColumns READ processedColumns NOTIFY recordsChanged)
    Q_PROPERTY(int bathymetryTileCount READ bathymetryTileCount NOTIFY recordsChanged)
    Q_PROPERTY(int mosaicTileCount READ mosaicTileCount NOTIFY recordsChanged)
    Q_PROPERTY(bool capacityFull READ capacityFull NOTIFY recordsChanged)
    Q_PROPERTY(int recordCount READ recordCount NOTIFY recordsChanged)
    Q_PROPERTY(qint64 retainedRawBytes READ retainedRawBytes NOTIFY recordsChanged)
    Q_PROPERTY(int rejectedColumns READ rejectedColumns NOTIFY recordsChanged)
    Q_PROPERTY(int unlocatedColumns READ unlocatedColumns NOTIFY recordsChanged)
    Q_PROPERTY(int epochConversionFailures READ epochConversionFailures NOTIFY recordsChanged)
    Q_PROPERTY(int datasetColumns READ datasetColumns NOTIFY recordsChanged)
public:
    explicit NavoKoggerChartBridge(QObject* parent = nullptr) : QObject(parent) {
        surfaceRefresh_.setSingleShot(true); surfaceRefresh_.setInterval(200);
        connect(&surfaceRefresh_,&QTimer::timeout,this,[this](){
            auto& service=NavoKoggerService::instance();
            surfaceMesh_=navoNativeSurfaceMesh(service.tiles(),service.dataset().getLlaRef());
            emit nativeSurfaceChanged();
        });
        isobathsRefresh_.setSingleShot(true); isobathsRefresh_.setInterval(250);
        connect(&isobathsRefresh_,&QTimer::timeout,this,[this](){
            auto& service=NavoKoggerService::instance();
            if(!service.isobathsEnabled())return;
            nativeIsobaths_=navoNativeIsobaths(pendingIsobaths_,service.dataset().getLlaRef(),
                                               service.isobathsStepMeters());
            emit nativeIsobathsChanged();
        });
        auto& service=NavoKoggerService::instance();
        connect(&service,&NavoKoggerService::isobathsSegmentsChanged,this,[this](const QVector<QVector3D>& lines){
            if(lines.isEmpty()){
                isobathsRefresh_.stop();pendingIsobaths_.clear();nativeIsobaths_.clear();
                emit nativeIsobathsChanged();return;
            }
            if(!serviceIsobathsEnabled())return;
            pendingIsobaths_=lines;
            if(!isobathsRefresh_.isActive())isobathsRefresh_.start();
        });
        connect(&service,&NavoKoggerService::tilesChanged,this,[this](){
            if(NavoKoggerService::instance().tileCount()==0) {
                surfaceRefresh_.stop();surfaceMesh_.clear();emit nativeSurfaceChanged();
            } else if(!surfaceRefresh_.isActive())surfaceRefresh_.start();
        });
        QObject::connect(&service,&NavoKoggerService::processingChanged,this,&NavoKoggerChartBridge::recordsChanged);
        QObject::connect(&service,&NavoKoggerService::geoSampleReady,this,&NavoKoggerChartBridge::geoSampleReady);
        QObject::connect(&service,&NavoKoggerService::bottomColumnReady,this,&NavoKoggerChartBridge::bottomColumnReady);
    }
    QVariantMap nativeSurfaceMesh() const {return surfaceMesh_;}
    QVariantMap nativeIsobaths() const {return nativeIsobaths_;}
    bool serviceIsobathsEnabled() const {return NavoKoggerService::instance().isobathsEnabled();}
    bool isobathsEnabled() const {return serviceIsobathsEnabled();}
    double isobathsStepMeters() const {return NavoKoggerService::instance().isobathsStepMeters();}
    Q_INVOKABLE void setIsobathsEnabled(bool enabled) {
        if(isobathsEnabled()==enabled)return;
        NavoKoggerService::instance().setIsobathsEnabled(enabled);
        emit isobathsSettingsChanged();
    }
    Q_INVOKABLE void setIsobathsStepMeters(double step) {
        const double prior=isobathsStepMeters();
        NavoKoggerService::instance().setIsobathsStepMeters(step);
        if(prior!=isobathsStepMeters())emit isobathsSettingsChanged();
    }
    bool channelReady() const {return !linkUuid_.isNull() && decoder_ && decoder_->chartAddress()>=0;}
    double bottomDepthM() const {return NavoKoggerService::instance().bottomDepth();}
    int processedColumns() const {return NavoKoggerService::instance().processedColumns();}
    int mosaicTileCount() const {return 0;}
    int bathymetryTileCount() const {return NavoKoggerService::instance().tileCount();}
    bool capacityFull() const {return NavoKoggerService::instance().capacityFull();}
    Q_INVOKABLE void setConnectionEndpoint(const QString& host,int port,bool udp) {
        const QUuid previous=linkUuid_;
        const QString name=host.trimmed().toLower();
        // An unbound UDP listener (empty remote host) is a valid live source.
        const QString identity=(udp&&name.isEmpty())?QStringLiteral("0.0.0.0"):name;
        linkUuid_=(identity.isEmpty()||port<1||port>65535)?QUuid():QUuid::createUuidV5(
            QUuid("{6ba7b811-9dad-11d1-80b4-00c04fd430c8}"),
            QString("navo-kogger+%1://%2:%3").arg(udp?"udp":"tcp",identity).arg(port).toUtf8());
        if(previous!=linkUuid_)clear();
        emit recordsChanged();
    }
    Q_INVOKABLE void requestReplaySurface() {
        auto& service=NavoKoggerService::instance();
        if(viewportValid_){service.requestVisibleRect(viewportN0_,viewportE0_,viewportN1_,viewportE1_);return;}
        float n0=INFINITY,e0=INFINITY,n1=-INFINITY,e1=-INFINITY;
        for(int i=0;i<service.dataset().size();++i) {
            const auto p=service.dataset().fromIndexCopy(i).getSonarPosition();
            if(!p.ned.isCoordinatesValid())continue;
            n0=std::min(n0,float(p.ned.n));n1=std::max(n1,float(p.ned.n));
            e0=std::min(e0,float(p.ned.e));e1=std::max(e1,float(p.ned.e));
        }
        if(std::isfinite(n0))service.requestVisibleRect(n0-20,e0-20,n1+20,e1+20);
    }
    Q_INVOKABLE bool requestNativeViewport(double south,double west,double north,double east) {
        auto& service=NavoKoggerService::instance();const auto reference=service.dataset().getLlaRef();
        if(!reference.isInit || !std::isfinite(south) || !std::isfinite(north) ||
           !std::isfinite(west) || !std::isfinite(east) || south>north || west>east ||
           south < -90 || north > 90 || west < -180 || east > 180 || east-west>180)return false;
        float n0=INFINITY,e0=INFINITY,n1=-INFINITY,e1=-INFINITY;
        for(const auto& lla:{LLA(south,west,0),LLA(south,east,0),LLA(north,west,0),LLA(north,east,0)}) {
            const NED ned(&lla,&reference);
            if(!ned.isCoordinatesValid())return false;
            n0=std::min(n0,float(ned.n));n1=std::max(n1,float(ned.n));
            e0=std::min(e0,float(ned.e));e1=std::max(e1,float(ned.e));
        }
        // Ignore world-scale requests; retained track refresh is the fallback.
        if(n1-n0>10000 || e1-e0>10000)return false;
        viewportN0_=n0;viewportE0_=e0;viewportN1_=n1;viewportE1_=e1;viewportValid_=true;
        service.requestVisibleRect(n0,e0,n1,e1);return true;
    }
    int recordCount() const { return adapter_.records().size(); }
    qint64 retainedRawBytes() const { return adapter_.retainedRawBytes(); }
    int rejectedColumns() const { return rejected_; }
    int unlocatedColumns() const { return unlocated_; }
    int epochConversionFailures() const { return epochFailures_; }
    int datasetColumns() const { return datasetColumns_; }
    Q_INVOKABLE void setDecoder(NavoKoggerDecoder* decoder) {
        if (connection_) QObject::disconnect(connection_);
        decoder_ = decoder;
        if (decoder_)
            connection_ = QObject::connect(decoder_, &NavoKoggerDecoder::chartColumnReady,
                                           this, &NavoKoggerChartBridge::capture);
    }
    Q_INVOKABLE void setPosition(double latitude, double longitude, double heading=qQNaN(), double pitch=qQNaN(), double roll=qQNaN()) {
        latitude_ = latitude;
        longitude_ = longitude;
        heading_=heading;pitch_=pitch;roll_=roll;
        positionUpdatedAt_=QDateTime::currentMSecsSinceEpoch();
    }
    Q_INVOKABLE void clear() {
        viewportValid_=false;
        adapter_.clear();
        isobathsRefresh_.stop(); pendingIsobaths_.clear(); nativeIsobaths_.clear();
        emit nativeIsobathsChanged();
        NavoKoggerService::instance().clear();
        rejected_ = 0;
        unlocated_ = 0;
        epochFailures_ = 0;
        datasetColumns_ = 0;
        emit recordsChanged();
    }
signals:
    void recordsChanged();
    void nativeSurfaceChanged();
    void nativeIsobathsChanged();
    void isobathsSettingsChanged();
    void geoSampleReady(const QVariantMap& sample);
    void bottomColumnReady(quint64 sequence,double depth);
private:
    void capture() {
        if (!decoder_) return;
        const bool fresh=QDateTime::currentMSecsSinceEpoch()-positionUpdatedAt_<=2000;
        if (!adapter_.append(*decoder_, fresh?latitude_:qQNaN(), fresh?longitude_:qQNaN())) {
            ++rejected_;
        } else {
            const auto& record = adapter_.records().last();
            if (!record.hasPosition()) ++unlocated_;
            const int address=decoder_->chartAddress();
            const ChannelId channel=(!linkUuid_.isNull()&&address>=0&&address<=255)
                ?ChannelId(linkUuid_,quint8(address)):ChannelId();
            if(channel.isValid()){
                if(NavoKoggerService::instance().ingest(record,channel,
                            fresh?heading_:qQNaN(),fresh?pitch_:qQNaN(),fresh?roll_:qQNaN()))++datasetColumns_;
                else ++epochFailures_;
            }
        }
        emit recordsChanged();
    }
    bool viewportValid_=false;
    float viewportN0_=0,viewportE0_=0,viewportN1_=0,viewportE1_=0;
    QTimer surfaceRefresh_;
    QTimer isobathsRefresh_;
    QVector<QVector3D> pendingIsobaths_;
    QVariantMap nativeIsobaths_;
    QVariantMap surfaceMesh_;
    QPointer<NavoKoggerDecoder> decoder_;
    QMetaObject::Connection connection_;
    NavoKoggerDatasetAdapter adapter_;
    double latitude_ = qQNaN();
    double longitude_ = qQNaN();
    int rejected_ = 0;
    int unlocated_ = 0;
    int epochFailures_ = 0;
    int datasetColumns_ = 0;
    QUuid linkUuid_;
    qint64 positionUpdatedAt_=0;
    double heading_=qQNaN(),pitch_=qQNaN(),roll_=qQNaN();
};
