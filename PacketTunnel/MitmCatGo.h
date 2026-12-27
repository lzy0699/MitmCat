#ifndef MITMCAT_GO_H
#define MITMCAT_GO_H

#ifdef __cplusplus
extern "C" {
#endif

void mitmcat_set_control_token(const char *token);
int mitmcat_start(int port, const char *log_path);
void mitmcat_stop(void);
char *mitmcat_captures_json(void);
char *mitmcat_captures_since_json(long long after_id);
void mitmcat_clear_captures(void);
void mitmcat_set_paused(int paused);
char *mitmcat_log_tail(void);
void mitmcat_clear_log(void);
void mitmcat_free_string(char *s);

#ifdef __cplusplus
}
#endif

#endif
