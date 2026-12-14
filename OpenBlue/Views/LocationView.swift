import MapKit
import SwiftUI

struct LocationView: View {
    @EnvironmentObject private var store: CarStore
    var body: some View {
        VStack(spacing: 12) {
            CompactStatusLine()
            if let coordinate = store.status.coordinate {
                Map(initialPosition: .region(MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)))) {
                    Marker(store.vehicle?.name ?? "Bilen", systemImage: "car.fill",
                           coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)).tint(.mint)
                }.id("\(coordinate.latitude),\(coordinate.longitude)").clipShape(RoundedRectangle(cornerRadius: 22))
            } else {
                ContentUnavailableView("Posisjon ukjent", systemImage: "mappin.slash", description: Text("Hent bilens sist kjente posisjon fra Hyundai."))
                    .frame(maxHeight: .infinity)
            }
            HStack(spacing: 12) {
                Button { Task { await store.locate() } } label: { Label("Hent", systemImage: "location").frame(maxWidth: .infinity).padding(8) }
                    .buttonStyle(.borderedProminent).disabled(store.busy)
                Button("Apple Kart") {
                    if let coordinate = store.status.coordinate {
                        MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))).openInMaps()
                    }
                }.buttonStyle(.bordered).disabled(store.status.coordinate == nil)
            }
            Text("Sist kjente posisjon · ikke kontinuerlig sporing").font(.system(size: 10)).foregroundStyle(.secondary)
        }.padding(.horizontal, 22).padding(.vertical, 10).background(Color.appBackground)
    }
}
