#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DiscPicker: UIViewControllerRepresentable {
    @Binding var showing:Bool
    let folder:Bool
    let result:(Result<URL,Error>)->Void

    final class Host:UIViewController,UIDocumentPickerDelegate,UIAdaptivePresentationControllerDelegate {
        var finish:((URL?)->Void)?
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) { close(urls.first) }
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) { close(nil) }
        func presentationControllerDidDismiss(_ presentationController:UIPresentationController) { close(nil) }
        private func close(_ url:URL?) {
            let handler=finish
            finish=nil
            handler?(url)
        }
    }
    func makeUIViewController(context:Context)->Host { Host() }
    func updateUIViewController(_ host:Host,context:Context) {
        guard showing,host.finish==nil else { return }
        host.finish={ url in
            showing=false
            if let url { result(.success(url)) }
        }
        let picker=UIDocumentPickerViewController(forOpeningContentTypes:folder ? [.folder]:[.data],asCopy:false)
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--picker-test") {
            picker.directoryURL=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first
        }
        #endif
        picker.delegate=host
        picker.modalPresentationStyle = .fullScreen
        DispatchQueue.main.async { host.present(picker,animated:true) { picker.presentationController?.delegate=host } }
    }
}
#endif
