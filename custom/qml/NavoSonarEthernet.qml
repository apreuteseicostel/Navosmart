import QtQuick
import NavoSmart.Backend 1.0
QtObject {
 id: root
 property alias host: transportObject.host
 property alias port: transportObject.port
 property alias udp: transportObject.udp
 property alias autoReconnect: transportObject.autoReconnect
 readonly property bool connected: transportObject.connected || replayMode
 readonly property bool replayActive: replayObject.active
 readonly property bool replayPaused: replayObject.paused
 readonly property double replaySpeed: replayObject.speed
 readonly property double replayPosition: replayObject.position
 readonly property double replaySize: replayObject.size
 readonly property bool replayIndexReady: replayObject.indexReady
 readonly property double replayIndexProgress: replayObject.indexProgress
 readonly property int replayColumnCount: replayObject.indexedColumns
 readonly property string replayError: replayObject.error
 readonly property var replayAnnotationAnchor: replayObject.annotationAnchor
 readonly property var replayAnnotations: replayObject.annotations
 readonly property string replayAnnotationError: replayObject.annotationError
 function saveReplayAnnotation(anchor,text,depth,temp) { return replayMode && replayObject.saveAnnotation(anchor,text,depth,temp) }
 function editReplayAnnotation(id,text) { return replayMode && replayObject.editAnnotation(id,text) }
 function removeReplayAnnotation(id) { return replayMode && replayObject.removeAnnotation(id) }
 readonly property bool recording: recorderObject.recording
 readonly property double recordingBytes: recorderObject.bytes
 readonly property string recordingError: recorderObject.error
 readonly property string recordingSavedName: recorderObject.savedName
 readonly property var recordings: recorderObject.sessions
 property NavoKoggerRecorder recorder: NavoKoggerRecorder { id: recorderObject }
 function startRecording(name) { return !replayMode && dataAlive && recorderObject.start(name) }
 function stopRecording() { return recorderObject.stop() }
 function refreshRecordings() { recorderObject.refresh() }
 property bool replayMode: false
 // Single shared selected KLF viewport position for both full-screen views
 // and dashboard replay map; never moves the real boat/autopilot.
 property real replayViewPosition: 0.5
 readonly property var indexedReplayGeoTrack: replayObject.indexedGeoTrack
 readonly property var replayViewGeo: replayMode && replayObject.indexReady
     ? replayObject.geoAtFraction(replayViewPosition) : ({})
 function startReplay(url) {
  recorderObject.stop(); transportObject.disconnectEndpoint(); replayObject.stop(); decoderObject.reset()
  replayMode=true; replayViewPosition=0.5; chartBridge.setConnectionEndpoint('replay:'+String(url),1,false)
  chartBridge.clear(); chartBridge.setPosition(NaN,NaN,NaN,NaN,NaN)
  var opened=replayObject.open(url)
  if(!opened)stopReplay()
  return opened
 }
 function stopReplay() { replayObject.stop(); replayMode=false; decoderObject.reset(); chartBridge.setConnectionEndpoint(root.host,root.port,root.udp); root.updateNativePosition() }
 function pauseReplay(paused) { replayObject.setPaused(paused) }
 function setReplaySpeed(speed) { replayObject.setSpeed(speed) }
 property NavoKoggerReplay replay: NavoKoggerReplay {
  id: replayObject
  onPositionReady: function(lat,lon,heading,pitch,roll) { chartBridge.setPosition(lat,lon,heading,pitch,roll) }
  onBytesReady: function(data) { decoderObject.feedBytes(data) }
  onPreviewLastColumnReady: decoderObject.flushPendingChart()
 }
 onNativeCapacityFullChanged: replayObject.setBlocked(nativeCapacityFull)
 readonly property string status: transportObject.status
 property double lastDepthMs: 0
 property double lastEchoMs: 0
 property double clockMs: 0
 readonly property bool dataAlive: !replayMode && transportObject.dataAlive && echoFresh
 readonly property bool echoFresh: !replayMode && connected && decoderObject.chartRawByteCount>0 && lastEchoMs>0 && clockMs-lastEchoMs<1500
 readonly property real bottomEchoStrength: computeBottomEchoStrength(decoderObject.echoSamples)
 function computeBottomEchoStrength(samples){ if(!echoFresh||!samples||!samples.length)return NaN; var n=Math.max(3,Math.floor(samples.length*0.10)),sum=0,cnt=0; for(var i=Math.max(0,samples.length-n);i<samples.length;i++){var v=Number(samples[i]);if(isFinite(v)){sum+=v;cnt++}} return cnt?sum/cnt:NaN }
 property Timer freshness: Timer { interval:500; repeat:true; running:transportObject.connected && !root.replayMode; onTriggered:root.clockMs=Date.now() }
 property alias depthM: decoderObject.depthM
 property alias waterTempC: decoderObject.waterTempC
 property alias echoSamples: decoderObject.echoSamples
 property alias compensatedSamples: decoderObject.compensatedSamples
 property alias chartRawBytes: decoderObject.chartRawBytes
 readonly property int chartRawByteCount: decoderObject.chartRawByteCount
 readonly property int chartResolution: decoderObject.chartResolution
 readonly property int chartAbsoluteOffset: decoderObject.chartAbsoluteOffset
 readonly property double chartSequence: decoderObject.chartSequence
 readonly property int chartVersion: decoderObject.chartVersion
 readonly property real chartResolutionMeters: decoderObject.chartResolutionMeters
 readonly property real chartOffsetMeters: decoderObject.chartOffsetMeters
 readonly property real chartRangeMeters: decoderObject.chartRangeMeters
 readonly property real processedBottomDepthM: chartBridge.bottomDepthM
 readonly property int processedColumns: chartBridge.processedColumns
 readonly property var nativeSurfaceMesh: chartBridge.nativeSurfaceMesh
 readonly property int bathymetryTileCount: chartBridge.bathymetryTileCount
 readonly property int mosaicTileCount: chartBridge.mosaicTileCount
 readonly property bool nativeChannelReady: chartBridge.channelReady
 readonly property bool nativeCapacityFull: chartBridge.capacityFull
 property var vehicle
 property double rxBytes: 0
 property int rxChunks: 0
 readonly property int nativeChartRecords: chartBridge.recordCount
 readonly property int nativeChartRejected: chartBridge.rejectedColumns
 readonly property double nativeChartRawBytes: chartBridge.retainedRawBytes
 onVehicleChanged: updateNativePosition()
 // No chart/map point may inherit a stale QGC coordinate without a valid
 // live GPS fix and MAVLink link. This tests validity, not GNSS timestamp age.
 // Read-only UI indicator; re-evaluates when QGC fix, coordinate or link changes.
 // A valid fix is not proof of transducer-time synchronization or HD accuracy.
 readonly property bool liveGpsUsable: root.liveGpsReady()
 function liveGpsReady() {
  var v=root.vehicle
  var fix=v && v.gps && v.gps.lock ? Number(v.gps.lock.rawValue) : NaN
  var c=v && v.coordinate ? v.coordinate : null
  return !root.replayMode && !!v && !!v.vehicleLinkManager &&
         !v.vehicleLinkManager.communicationLost && isFinite(fix) && fix>=3 &&
         !!c && c.isValid && typeof c.latitude==="number" && isFinite(c.latitude) &&
         typeof c.longitude==="number" && isFinite(c.longitude) &&
         Math.abs(c.latitude)<=90 && Math.abs(c.longitude)<=180
 }
 function updateNativePosition(){
  if(replayMode)return
  var c=root.liveGpsReady() ? vehicle.coordinate : null
  var lat=c ? c.latitude : NaN, lon=c ? c.longitude : NaN
  chartBridge.setPosition(lat,
                          lon,
                          vehicle && vehicle.heading ? vehicle.heading.rawValue : NaN,
                          vehicle && vehicle.pitch ? vehicle.pitch.rawValue : NaN,
                          vehicle && vehicle.roll ? vehicle.roll.rawValue : NaN)
 }
 property NavoKoggerChartBridge nativeBridge: NavoKoggerChartBridge {
  id: chartBridge
  Component.onCompleted: { setConnectionEndpoint(root.host,root.port,root.udp); setDecoder(decoderObject); root.updateNativePosition() }
  onGeoSampleReady: function(sample){ var published={}; for(var key in sample)published[key]=sample[key]; published.replay=root.replayMode; root.geoSample(published) }
  onBottomColumnReady: function(sequence,depth){root.bottomColumnReady(sequence,depth)}
 }
 property Timer nativeSurfaceRefresh: Timer {
  interval:2000; repeat:true; running:root.connected
  onTriggered:chartBridge.requestReplaySurface()
 }
 property Connections gpsUpdates: Connections {
  target: root.vehicle || null
  ignoreUnknownSignals: true
  function onCoordinateChanged(){root.updateNativePosition()}
 }
 property Connections fixUpdates: Connections {
  target: root.vehicle && root.vehicle.gps ? root.vehicle.gps.lock : null
  ignoreUnknownSignals: true
  function onRawValueChanged(){root.updateNativePosition()}
 }
 property Connections linkUpdates: Connections {
  target: root.vehicle ? root.vehicle.vehicleLinkManager : null
  ignoreUnknownSignals: true
  function onCommunicationLostChanged(){root.updateNativePosition()}
 }
 signal geoSample(var sample)
 signal bottomColumnReady(double sequence,real depth)
 function connectSonar(){ stopReplay(); transportObject.connectEndpoint() }
 function disconnectSonar(){ recorderObject.stop(); stopReplay(); transportObject.disconnectEndpoint(); decoderObject.reset() }
 function connectToSonar(){ connectSonar() }
 function disconnectFromSonar(){ disconnectSonar() }
 property NavoEthernetTransport transport: NavoEthernetTransport {
  id: transportObject
  onConnectedChanged: if(!connected && !root.replayMode) { root.lastDepthMs=0; root.lastEchoMs=0; decoderObject.reset() }
  onEndpointChanged: { recorderObject.stop(); decoderObject.reset(); chartBridge.setConnectionEndpoint(host,port,udp) }
  onBytesReceived: function(data){ if(root.replayMode)return; root.rxBytes += (data.byteLength !== undefined ? data.byteLength : data.length); root.rxChunks += 1;
   var v=root.vehicle
   var valid=root.liveGpsReady()
   recorderObject.append(data,valid?v.coordinate.latitude:NaN,valid?v.coordinate.longitude:NaN,
                         v && v.heading?v.heading.rawValue:NaN,v && v.pitch?v.pitch.rawValue:NaN,v && v.roll?v.roll.rawValue:NaN)
   decoderObject.feedBytes(data) }
 }
 property NavoKoggerDecoder decoder: NavoKoggerDecoder {
  id: decoderObject
  onEchoSamplesChanged: {
   if(!chartRawByteCount){root.lastEchoMs=0;return}
   root.lastEchoMs=Date.now(); root.clockMs=root.lastEchoMs
   // The native bridge accepts CHART v0 and v1; don't double-save v1
   // data through the parallel legacy geoSample path.
   if(root.nativeChannelReady && decoderObject.chartVersion<=1)return
   // Publish only completed CHART columns paired with recent depth and valid GPS.
   if(root.replayMode || !isFinite(depthM) || depthM<=0 || root.lastDepthMs<=0 ||
      root.lastEchoMs-root.lastDepthMs>1500 || !root.liveGpsReady()) return
   root.geoSample({time:root.lastEchoMs,lat:root.vehicle.coordinate.latitude,
                   lon:root.vehicle.coordinate.longitude,
                   heading:root.vehicle.heading ? root.vehicle.heading.rawValue : NaN,
                   depth:depthM,temp:waterTempC,bottomEcho:root.bottomEchoStrength,
                   chartResolution:decoderObject.chartResolution,
                   chartAbsoluteOffset:decoderObject.chartAbsoluteOffset,
                   chartVersion:decoderObject.chartVersion,
                   chartResolutionMeters:decoderObject.chartResolutionMeters,
                   chartOffsetMeters:decoderObject.chartOffsetMeters,
                   chartRangeMeters:decoderObject.chartRangeMeters})
  }
  onDepthChanged: {
   if(!isFinite(depthM) || depthM<=0) return
   root.lastDepthMs=Date.now(); root.clockMs=root.lastDepthMs
  }
 }
}
