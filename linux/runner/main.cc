#include "my_application.h"

int main(int argc, char** argv) {
  // With the OpenGL thread of Mesa, Flutter (seen with 3.50.4) sometimes draws
  // a gradient as a black box for a frame: the fade of a cut post flickers.
  // It must be set before OpenGL starts; the user can still set it to true.
  g_setenv("mesa_glthread", "false", FALSE);

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
