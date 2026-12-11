import { describe, it, expect, vi } from 'vitest';
import JsonEditor from '@/components/shared/JsonEditor.vue';
import { mountApp } from './helpers';

// vanilla-jsoneditor (inside json-editor-vue) can't run under jsdom, so the
// inner editor is replaced by a stub that renders a plain element and
// re-emits update:modelValue on demand.
vi.mock('json-editor-vue', () => ({
   default: {
      name: 'JsonEditorVue',
      props: ['modelValue'],
      emits: ['update:modelValue'],
      template: '<div class="inner-editor" contenteditable="true"></div>',
   },
}));

const mountEditor = onInput => mountApp(JsonEditor, {
   props: { value: { a: 1 }, mode: 'text', onInput },
});

describe('JsonEditor.vue', () => {
   // The inner editor's contenteditable fires native `input` events on every
   // keystroke; they bubble to this component's root element and must not
   // reach the caller's @input handler, which expects the edited value.
   it('does not pass native input events from the editor to the caller', async () => {
      const onInput = vi.fn();
      const wrapper = mountEditor(onInput);
      wrapper.find('.inner-editor').element.dispatchEvent(new Event('input', { bubbles: true }));
      await wrapper.vm.$nextTick();
      expect(onInput).not.toHaveBeenCalled();
   });

   it('emits the edited value as input', async () => {
      const onInput = vi.fn();
      const wrapper = mountEditor(onInput);
      wrapper.findComponent({ name: 'JsonEditorVue' }).vm.$emit('update:modelValue', '{"a": 2}');
      await wrapper.vm.$nextTick();
      expect(onInput).toHaveBeenCalledWith('{"a": 2}');
   });
});
