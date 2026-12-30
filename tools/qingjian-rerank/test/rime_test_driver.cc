#include <windows.h>

#include <cstdio>

#include <rime_api.h>

int main(int argc, char** argv) {
  if (argc < 5) {
    std::fprintf(stderr,
                 "usage: rime_test_driver <shared-data> <user-data> <schema> "
                 "<keys>\n");
    return 2;
  }
  SetConsoleOutputCP(CP_UTF8);
  RimeApi* rime = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.app_name = "rime.console";
  traits.shared_data_dir = argv[1];
  traits.user_data_dir = argv[2];
  traits.log_dir = argv[2];
  traits.min_log_level = 1;
  rime->setup(&traits);
  rime->initialize(nullptr);
  if (rime->start_maintenance(True)) {
    rime->join_maintenance_thread();
  }
  RimeSessionId session = rime->create_session();
  if (!session) {
    std::fprintf(stderr, "create_session failed\n");
    return 3;
  }
  if (!rime->select_schema(session, argv[3])) {
    std::fprintf(stderr, "select_schema failed: %s\n", argv[3]);
  }
  Bool handled = rime->simulate_key_sequence(session, argv[4]);
  std::printf("handled=%d keys=%s\n", !!handled, argv[4]);
  RIME_STRUCT(RimeContext, ctx);
  if (rime->get_context(session, &ctx)) {
    if (ctx.composition.preedit) {
      std::printf("preedit: %s\n", ctx.composition.preedit);
    }
    std::printf("page=%d highlighted=%d candidates=%d\n", ctx.menu.page_no,
                ctx.menu.highlighted_candidate_index, ctx.menu.num_candidates);
    for (int i = 0; i < ctx.menu.num_candidates; ++i) {
      std::printf("%d. %s", i + 1, ctx.menu.candidates[i].text);
      if (ctx.menu.candidates[i].comment) {
        std::printf(" (%s)", ctx.menu.candidates[i].comment);
      }
      std::printf("\n");
    }
    rime->free_context(&ctx);
  } else {
    std::fprintf(stderr, "get_context failed\n");
  }
  rime->destroy_session(session);
  rime->finalize();
  return 0;
}
