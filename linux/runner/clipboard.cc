#include "clipboard.h"

#include <gtk/gtk.h>

namespace {

// Encoding a full-screen capture can take a while. Keep it off GTK's event loop.
void save_image(GTask* task, gpointer, gpointer data, GCancellable*) {
  g_autoptr(GFileIOStream) stream = nullptr;
  g_autoptr(GFile) file = g_file_new_tmp("uplink-paste-XXXXXX.png", &stream, nullptr);
  if (file == nullptr) {
    g_task_return_pointer(task, nullptr, nullptr);
    return;
  }
  GOutputStream* out = g_io_stream_get_output_stream(G_IO_STREAM(stream));
  const bool saved = gdk_pixbuf_save_to_stream(GDK_PIXBUF(data), out, "png", nullptr, nullptr, nullptr);
  if (!g_io_stream_close(G_IO_STREAM(stream), nullptr, nullptr) || !saved) {
    g_file_delete(file, nullptr, nullptr);
    g_task_return_pointer(task, nullptr, nullptr);
    return;
  }
  g_task_return_pointer(task, g_file_get_path(file), g_free);
}

void saved(GObject* source, GAsyncResult* result, gpointer) {
  g_autofree gchar* path = static_cast<gchar*>(g_task_propagate_pointer(G_TASK(result), nullptr));
  g_autoptr(FlValue) reply = path ? fl_value_new_string(path) : fl_value_new_null();
  fl_method_call_respond_success(FL_METHOD_CALL(source), reply, nullptr);
}

void received(GtkClipboard*, GdkPixbuf* image, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  if (image == nullptr) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  g_autoptr(GTask) task = g_task_new(call, nullptr, saved, nullptr);
  g_task_set_task_data(task, g_object_ref(image), g_object_unref);
  g_task_run_in_thread(task, save_image);
}

// Avoid asking for each image format in turn on ordinary text pastes.
void targets(GtkClipboard* clipboard, GdkAtom* types, gint count, gpointer data) {
  if (count > 0 && gtk_targets_include_image(types, count, FALSE)) {
    gtk_clipboard_request_image(clipboard, received, data);
  } else {
    received(clipboard, nullptr, data);
  }
}

}  // namespace

void paste_image(FlMethodCall* call) {
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gtk_clipboard_request_targets(clipboard, targets, g_object_ref(call));
}
