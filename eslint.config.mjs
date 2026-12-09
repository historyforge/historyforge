import globals from 'globals'

export default [
  {
    files: ['**/*.{js,jsx}'],
    languageOptions: {
      ecmaVersion: 'latest',
      sourceType: 'module',
      parserOptions: { ecmaFeatures: { jsx: true } },
      globals: globals.browser
    },
    plugins: {
      local: {
        rules: {
          'jsx-uses-react': {
            create({ sourceCode }) {
              // The classic JSX transform uses React for elements and fragments.
              const markReactUsed = node => sourceCode.markVariableAsUsed('React', node)

              return {
                JSXOpeningElement: markReactUsed,
                JSXOpeningFragment: markReactUsed
              }
            }
          }
        }
      }
    },
    rules: {
      'no-undef': 'error',
      'no-unused-vars': ['error', { args: 'none', caughtErrors: 'none' }],
      'local/jsx-uses-react': 'error'
    }
  },
  {
    files: ['app/javascript/cms.js'],
    languageOptions: { globals: globals.commonjs }
  }
]
